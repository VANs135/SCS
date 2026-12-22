class_name MatchSession
extends RefCounted

const Proto = preload("res://scripts/net/protocol.gd")
const Manifest = preload("res://scripts/net/content_manifest.gd")
const Flow = preload("res://scripts/core/decision_flow.gd")
const NetCaps = preload("res://scripts/net/net_caps.gd")
const NetAirdrop = preload("res://scripts/net/airdrop_net.gd")

## 单盘裁判：一条命令队列、两个固定席位、一个序号。
##
## 口径按《SCS联机方案》第 6 节：
##   - 客户端只交意图；阵营、骰点、战果、VP 都由裁判从当前会话与 GameState 取；
##   - `matchId + seat + commandId` 查回执，重发返回原结果，同 ID 换内容拒绝；
##   - 先校验 expectedSeq，再校验阶段/席位/待选归属；
##   - 规则结算、新状态、事件、待选、随机数位置、回执作为同一笔提交落盘；
##   - 落盘失败退回上一份成功局面，不确认未保存的操作。
##
## 这个类不依赖场景树与 UI；直连（房主进程）与托管（server/match_main.gd）
## 用的是同一套。单局独占一个进程，避免 HexGrid 静态地图跨作品串图。

const ST_DEF_LOSS := "def_loss"
const ST_DONE := "done"

var match_id := ""
var work_id := ""
var scenario_id := ""
var content := {}            # 开局钉住的作品/剧本/规则内容清单
var seed_value := 0
var state = null
var seats := {}                 # seatId -> side
var seq := 0
var combat := {}                # {d, stage, plan}
var step_pending := {}          # 当前待选的减损项 {slot, pending, target}
var step_queue: Array = []      # 同一命令解析出的后续减损项，按顺序排队
var decision := {}              # 当前待选（含内部 pending 字段）
var decision_counter := 0
var interrupt := {}             # 1.6b 插入态：{side, kind, turn, phase}
var pending_barrage := {}       # 1.6b/1.6e 已宣布未结算的炮击：{side, target, picks, units, air, airBreakdown}
var receipts := {}              # commandId -> {seq, digest, kind}
var last_air := {}              # 最近一次空降命令的公开结果，供双方盘面提示
var last_engineer := {}         # 最近一次工兵作业结果，供本席弹提示/掷骰卡
var store = null                # NetMatchStore 或 null（纯内存测试）
var last_error := ""


## 新局：state 必须是已 load_work 的实例。返回开局快照是否写成功。
func setup_new(game_state, seat_map: Dictionary, store_ref = null,
		work: String = "", scenario: String = "") -> Dictionary:
	state = game_state
	seats = seat_map.duplicate()
	work_id = work if work != "" else str(state.work.get("workId", ""))
	scenario_id = scenario if scenario != "" else str(state.scenario.get("scenarioId", ""))
	var gate: Dictionary = NetCaps.scenario_gate(work_id, scenario_id)
	if not bool(gate.get("ok", false)):
		return {"ok": false, "error": str(gate.get("reason", "本剧本未开放联机")),
			"code": Proto.ERR_UNSUPPORTED}
	if store_ref != null and str((store_ref as Object).get("match_id")) != "":
		match_id = str(store_ref.match_id)
	if match_id == "":
		match_id = "m_%d" % int(Time.get_ticks_msec())
	content = Manifest.build(work_id, scenario_id)
	seed_value = int(state.seed_value)
	seq = 0
	combat = {}
	step_pending = {}
	step_queue = []
	decision = {}
	decision_counter = 0
	interrupt = {}
	pending_barrage = {}
	receipts = {}
	last_air = {}
	last_engineer = {}
	store = store_ref
	_refresh_decision()
	if store != null:
		var r: Dictionary = store.write_checkpoint(0, snapshot())
		if not bool(r.get("ok", false)):
			last_error = str(r.get("error", "checkpoint"))
			return r
	return {"ok": true, "seq": 0}


func seat_side(seat: String) -> String:
	return str(seats.get(seat, ""))


func side_seat(side: String) -> String:
	for s in seats:
		if str(seats[s]) == side:
			return str(s)
	return ""


## 空袭是否可以由非当前行动方出手：交给作品 profile 的阶段表判断，
## 而不是把 1.6b 的打断方写死在协议层。
func _air_phase_allows(side: String) -> bool:
	if state == null or state.profile == null:
		return false
	if not state.profile.has_method("air_strike_phases"):
		return false
	if not state.profile.has_method("air_strike_interrupt_side"):
		return false
	if str(state.profile.air_strike_interrupt_side()) != side:
		return false
	return state.profile.air_strike_phases(side).has(state.phase_key())


## 1.6b 插入态：非行动方拿到操作权，行动方的命令先锁住，直到插入方打完/放弃。
## 这里只做“谁现在能动手”的门闩，具体能做什么仍由 air_strike 的规则校验负责。
func _interrupt_side() -> String:
	return str(interrupt.get("side", "")) if not interrupt.is_empty() else ""


func _begin_air_interrupt(side: String) -> Dictionary:
	if state == null:
		return {"ok": false, "error": Proto.ERR_ILLEGAL}
	if not interrupt.is_empty():
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "已有插入行动未结束"}
	if side == str(state.active_side):
		return {"ok": false, "error": Proto.ERR_WRONG_SEAT}
	if not _air_phase_allows(side):
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "当前阶段不能插入空袭"}
	if state.air_remaining(side) <= 0:
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "本回合没有可用空袭"}
	if state.air_targets(side).is_empty():
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "没有可打击的目标"}
	interrupt = {
		"side": side,
		"kind": "air_strike",
		"turn": int(state.turn),
		"phase": str(state.phase_key()),
	}
	return {"ok": true, "events": ["%s 插入空袭（1.6b）" % state.side_name(side)]}


func _end_air_interrupt(side: String) -> Dictionary:
	if interrupt.is_empty():
		return {"ok": true}
	if side != str(interrupt.get("side", "")):
		return {"ok": false, "error": Proto.ERR_WRONG_SEAT}
	if not decision.is_empty() or not step_pending.is_empty():
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "先完成当前减损选择"}
	interrupt = {}
	return {"ok": true, "events": ["插入空袭结束，恢复原行动方"]}


## 空袭额度用完就自动放开行动方，客户端不必再补一条 end。
func _close_interrupt_if_spent(side: String) -> void:
	if interrupt.is_empty() or side != str(interrupt.get("side", "")):
		return
	if state == null:
		return
	if state.air_remaining(side) <= 0:
		interrupt = {}


## 入口：客户端发来的任意消息。返回
## {ok, code, seq, messages:{seat: msg}, duplicate?}
## messages 由传输层按席位下发；裁判不直接把别人的视图塞给本席。
func submit(msg) -> Dictionary:
	var env: Dictionary = Proto.validate(msg)
	if not bool(env.get("ok", false)):
		return _fail(str(env.get("error", Proto.ERR_BAD_ENVELOPE)))
	var type := str(env.get("type", ""))
	var seat := str((msg as Dictionary).get("seat", ""))
	if not seats.has(seat):
		return _fail(Proto.ERR_NOT_JOINED)
	if type == Proto.T_COMMAND:
		return _handle_command(msg, seat)
	if type == Proto.T_ANSWER:
		return _handle_answer(msg, seat)
	return _fail(Proto.ERR_UNKNOWN_TYPE)


func _handle_command(msg: Dictionary, seat: String) -> Dictionary:
	var side := seat_side(seat)
	var command_id := str(msg.get("commandId", ""))
	var kind := str(msg.get("kind", ""))
	var payload = msg.get("payload", {})
	var expected := int(msg.get("expectedSeq", -1))
	if command_id.length() < 8 or command_id.length() > 96:
		return _fail(Proto.ERR_BAD_ENVELOPE)
	var content := Proto.digest({"kind": kind, "payload": payload})
	if receipts.has(command_id):
		var old: Dictionary = receipts[command_id]
		if str(old.get("digest", "")) != content:
			return _fail(Proto.ERR_DUP_CONFLICT)
		# 同一条命令重发：返回当前已提交的结果，不重复结算。
		return {"ok": true, "seq": seq, "duplicate": true,
			"messages": _broadcast(Proto.make_committed(match_id, seq,
				{}, state.log_lines.slice(maxi(0, state.log_lines.size() - 2)), _public_decision(seat)))}
	if expected != seq:
		return _fail(Proto.ERR_STALE_SEQ if expected < seq else Proto.ERR_FUTURE_SEQ)
	if bool(state.game_over):
		return _fail(Proto.ERR_MATCH_OVER)
	if not decision.is_empty() and kind != Proto.T_ANSWER:
		return _fail(Proto.ERR_ILLEGAL, "还有待选事项未完成")
	var check: Dictionary = Proto.validate_payload(kind, payload)
	if not bool(check.get("ok", false)):
		return _fail(str(check.get("error", Proto.ERR_BAD_PAYLOAD)))
	# 1.6b：插入态优先于普通席位门禁。插入方只能打空袭/结束插入；
	# 原行动方的移动、炮击、战斗、结束阶段都先锁住。
	var interrupt_cmd := kind == "air_interrupt_begin" or kind == "air_interrupt_end"
	if not interrupt_cmd and not interrupt.is_empty():
		if kind != "air_strike" or side != _interrupt_side():
			return _fail(Proto.ERR_ILLEGAL, "对手正在插入空袭，先等它结束")
	# 1.6b/1.6e：已宣布但尚未结算的炮击进入反应窗。原行动方只能结算；
	# 德军只能先点空军栏进入插入态再空袭；其余命令一律锁住。
	if not pending_barrage.is_empty():
		var pending_side := str(pending_barrage.get("side", ""))
		if kind == "barrage_resolve":
			if side != pending_side:
				return _fail(Proto.ERR_WRONG_SEAT)
		elif kind in ["air_interrupt_begin", "air_interrupt_end"]:
			pass
		elif kind == "air_strike":
			if interrupt.is_empty() and side != pending_side:
				return _fail(Proto.ERR_ILLEGAL, "插入空袭前先点空军栏")
		else:
			return _fail(Proto.ERR_ILLEGAL, "先结算已宣布的炮击")
	if not interrupt_cmd and kind not in ["setup_place", "setup_auto", "setup_confirm"] \
			and not (kind == "engineer" and str((payload as Dictionary).get("kind", "")) == "setup_ferry") \
			and side != str(state.active_side):
		# 1.6b：作品允许的打断方在自己的空袭阶段也能出手，不能只看 active_side。
		# FJ 的防空待选由盟军作答，同样不能按 active_side=axis 挡回去。
		if kind != "air_strike" or not _air_phase_allows(side):
			if not NetAirdrop.side_can_act(state, side, kind):
				return _fail(Proto.ERR_WRONG_SEAT)
	var before := snapshot()
	var apply := _apply_command(kind, side, payload)
	if not bool(apply.get("ok", false)):
		_restore(before)
		return _fail(str(apply.get("error", Proto.ERR_ILLEGAL)),
			str(apply.get("detail", "")))
	seq += 1
	receipts[command_id] = {"seq": seq, "digest": content, "kind": kind}
	_trim_receipts()
	_refresh_decision()
	var persisted := _persist()
	if not bool(persisted.get("ok", false)):
		_restore(before)
		return _fail(Proto.ERR_STORE_FAILED, str(persisted.get("error", "")))
	if kind == "end_phase" or kind == "setup_confirm":
		# 阶段边界额外写一份完整检查点，崩溃恢复不用从开局快照重放整局。
		# 检查点失败不回滚已提交命令：日志仍然完整，load_latest 会继续用旧检查点 + 日志。
		if store != null:
			store.write_checkpoint(seq, snapshot())
	var air_last = apply.get("last", {})
	last_air = {}
	if air_last is Dictionary and not (air_last as Dictionary).is_empty():
		last_air = (air_last as Dictionary).duplicate(true)
		last_air["seq"] = seq
	var eng_last = apply.get("engineer", {})
	last_engineer = {}
	if eng_last is Dictionary and not (eng_last as Dictionary).is_empty():
		last_engineer = (eng_last as Dictionary).duplicate(true)
		last_engineer["seq"] = seq
	var events: Array = apply.get("events", state.log_lines.slice(
		maxi(0, state.log_lines.size() - 3)))
	var messages := _broadcast(Proto.make_committed(match_id, seq, {},
		events, _public_decision(seat)))
	# 每个席位拿到的是自己的视图，不是对手的。
	for s in seats:
		messages[s] = Proto.make_committed(match_id, seq, view_for(s),
			events, _public_decision(s))
	return {"ok": true, "seq": seq, "messages": messages}


func _handle_answer(msg: Dictionary, seat: String) -> Dictionary:
	var side := seat_side(seat)
	var decision_id := str(msg.get("decisionId", ""))
	var expected := int(msg.get("expectedSeq", -1))
	var choice = msg.get("choice", {})
	if expected != seq:
		return _fail(Proto.ERR_STALE_SEQ if expected < seq else Proto.ERR_FUTURE_SEQ)
	if bool(state.game_over):
		return _fail(Proto.ERR_MATCH_OVER)
	if decision.is_empty():
		return _fail(Proto.ERR_BAD_DECISION, "当前没有待选")
	if decision_id != str(decision.get("id", "")):
		return _fail(Proto.ERR_BAD_DECISION, "待选已变化")
	if str(decision.get("owner", "")) != side:
		return _fail(Proto.ERR_NOT_DECIDER)
	if not choice is Dictionary:
		return _fail(Proto.ERR_BAD_PAYLOAD)
	if msg.has("kind") and str(msg.get("kind", "")) != str(decision.get("kind", "")):
		return _fail(Proto.ERR_BAD_DECISION)
	var before := snapshot()
	var answer: Dictionary = Flow.apply_answer(state, combat, decision, choice)
	if bool(answer.get("ok", false)) and str(decision.get("kind", "")) == Flow.K_STEP_LOSS:
		_advance_step_pending()
	if not bool(answer.get("ok", false)):
		_restore(before)
		return _fail(str(answer.get("error", Proto.ERR_ILLEGAL)),
			str(answer.get("detail", "")))
	seq += 1
	_refresh_decision()
	var persisted := _persist()
	if not bool(persisted.get("ok", false)):
		_restore(before)
		return _fail(Proto.ERR_STORE_FAILED, str(persisted.get("error", "")))
	last_engineer = {}
	var events: Array = state.log_lines.slice(maxi(0, state.log_lines.size() - 3))
	var messages := {}
	for s in seats:
		messages[s] = Proto.make_committed(match_id, seq, view_for(s),
			events, _public_decision(s))
	return {"ok": true, "seq": seq, "messages": messages}


# ---------------------------------------------------------------- 命令执行

func _apply_command(kind: String, side: String, payload: Dictionary) -> Dictionary:
	match kind:
		"setup_place":
			return _do_setup_place(side, payload)
		"setup_auto":
			return _do_setup_auto(side)
		"setup_confirm":
			return _do_setup_confirm(side)
		"move":
			return _do_move(side, payload)
		"finish_move":
			state.finish_move(payload.get("unitIds", []))
			return {"ok": true}
		"combat":
			return _do_combat(side, payload)
		"overrun":
			return _do_overrun(side, payload)
		"barrage":
			return _do_barrage(side, payload)
		"barrage_begin":
			return _do_barrage_begin(side, payload)
		"barrage_resolve":
			return _do_barrage_resolve(side)
		"air_strike":
			return _do_air_strike(side, payload)
		"air_split":
			return _do_air_split(side, payload)
		"rule_action":
			return _do_rule_action(side, payload)
		"engineer":
			return _do_engineer(side, payload)
		"repl_draw", "repl_place", "repl_return", "repl_flip", "repl_undo_flip":
			return _do_replacement(side, kind, payload)
		"air_interrupt_begin":
			return _begin_air_interrupt(side)
		"air_interrupt_end":
			return _end_air_interrupt(side)
		"air_drop", "air_adjust", "air_dz_choose", "air_dz_place", "air_dz_unplace", "air_dz_historical", "air_dz_confirm", "air_plan", "air_plan_cancel", "air_plan_historical", "air_plan_resolve", "air_choice":
			return NetAirdrop.handle(state, side, kind, payload)
		"end_phase":
			return _do_end_phase(side)
	return {"ok": false, "error": Proto.ERR_UNKNOWN_KIND}


func _do_setup_place(side: String, payload: Dictionary) -> Dictionary:
	if not state.setup_active or side != str(state.setup_side):
		return {"ok": false, "error": Proto.ERR_WRONG_SEAT}
	var hx := str(payload.get("hex", ""))
	for raw in payload.get("units", []):
		var uid := str(raw)
		var r: Dictionary = state.setup_place_unit(uid, hx)
		if not bool(r.get("ok", false)):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": str(r.get("reason", ""))}
	return {"ok": true}


func _do_setup_auto(side: String) -> Dictionary:
	if not state.setup_active or side != str(state.setup_side):
		return {"ok": false, "error": Proto.ERR_WRONG_SEAT}
	var n: int = state.setup_auto_side(side)
	var events: Array = []
	if n > 0:
		events.append("%s 自动初设 %d 个单位" % [state.side_name(side), n])
	return {"ok": true, "events": events}


func _do_setup_confirm(side: String) -> Dictionary:
	if not state.setup_active or side != str(state.setup_side):
		return {"ok": false, "error": Proto.ERR_WRONG_SEAT}
	var fs: Dictionary = state.setup_engineer_ferry()
	if not fs.is_empty() and str(fs.get("side", "")) == str(state.setup_side) \
			and not state.setup_engineer_ferry_placed():
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "先指定初设渡口"}
	if not state.setup_confirm_side():
		return {"ok": false, "error": Proto.ERR_ILLEGAL}
	return {"ok": true}


func _do_move(side: String, payload: Dictionary) -> Dictionary:
	var target := str(payload.get("target", ""))
	var ids: Array = payload.get("unitIds", [])
	for raw in ids:
		var uid := str(raw)
		if str(state.unit_side(uid)) != side:
			return {"ok": false, "error": Proto.ERR_WRONG_SEAT}
		if not state.reachable(uid).has(target):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": "%s 走不到 %s" % [uid, target]}
	# 裁判自己算路径与代价，客户端不提供 dist/field 缓存。
	for raw in ids:
		if not state.move_unit(str(raw), target):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": str(state.notice)}
	return {"ok": true}


func _do_combat(side: String, payload: Dictionary) -> Dictionary:
	if int(state.phase) != GameState.Phase.COMBAT:
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "当前不是战斗阶段"}
	if not combat.is_empty():
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "上一场战斗未结算"}
	var target := str(payload.get("target", ""))
	var attackers: Array = payload.get("attackers", [])
	var legal: Array = state.attackers_for(target, side)
	for raw in attackers:
		if not legal.has(str(raw)):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": "%s 不能参加这次攻击" % str(raw)}
	state.notice = ""
	var d: Dictionary = state.roll_combat(target, attackers)
	if d.is_empty() or not bool(d.get("ok", false)):
		return {"ok": false, "error": Proto.ERR_ILLEGAL,
			"detail": str(d.get("reason", state.notice))}
	combat = {"d": d, "stage": ST_DEF_LOSS, "plan": {}}
	return {"ok": true}


## 移动/进击阶段的突袭（6.0）：与战斗共用同一套战果待选流程，
## 由裁判掷骰、记录突袭花费并交给 Flow 分发守方/攻方选择。
func _do_overrun(side: String, payload: Dictionary) -> Dictionary:
	if not combat.is_empty():
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "上一场战斗未结算"}
	var uid := str(payload.get("uid", ""))
	var target := str(payload.get("target", ""))
	if not state.is_alive(uid) or str(state.unit_side(uid)) != side:
		return {"ok": false, "error": Proto.ERR_WRONG_SEAT}
	state.notice = ""
	var d: Dictionary = state.resolve_overrun(uid, target, true)
	if d.is_empty() or not bool(d.get("ok", false)):
		return {"ok": false, "error": Proto.ERR_ILLEGAL,
			"detail": str(d.get("reason", state.notice))}
	combat = {"d": d, "stage": ST_DEF_LOSS, "plan": {}}
	return {"ok": true}


func _do_barrage(side: String, payload: Dictionary) -> Dictionary:
	var phase := int(state.phase)
	if phase != GameState.Phase.BARRAGE and phase != GameState.Phase.PRE_BARRAGE:
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "当前不是炮击阶段"}
	var target := str(payload.get("target", ""))
	var units: Array = payload.get("units", [])
	var onmap: Array = []
	var air_regular := 0
	var air_breakdown := 0
	for raw in units:
		var id := str(raw)
		# 炮击窗把空袭按“一枚标记一项”列出来（1.11），所以这里按枚数收，
		# 旧客户端只发一个 "air_strike" 的写法仍然算 1 枚正牌。
		if id == "air_strike" or id.begins_with("air_strike#"):
			if id.contains("#b"):
				air_breakdown += 1
			else:
				air_regular += 1
		else:
			onmap.append(id)
	var has_air := air_regular + air_breakdown > 0
	if onmap.is_empty() and not has_air:
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "没有可结算的炮兵"}
	if has_air and state.air_committed_left(target) <= 0 \
			and not state.air_targets(side).has(target):
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "空袭无法加入此炮击"}
	var declared: Dictionary = state.declare_barrage(target, onmap,
		side if has_air else "")
	if declared.is_empty() or not bool(declared.get("ok", false)):
		return {"ok": false, "error": Proto.ERR_ILLEGAL,
			"detail": str(declared.get("reason", ""))}
	var resolved := 0
	for raw in declared.get("uids", onmap):
		var uid := str(raw)
		var r: Dictionary = state.resolve_barrage(uid, target)
		if r.is_empty() or not bool(r.get("ok", false)):
			continue
		resolved += 1
		_queue_shot_choices(r, target)
	if has_air:
		# 1.10：同一格的火力先全部点名再结算第一发，所以按枚数一次登记。
		var air_count := air_regular + air_breakdown
		var air_decl: Dictionary = state.declare_air_strike(side, target, air_count,
			air_breakdown > 0)
		if air_decl.is_empty() or not bool(air_decl.get("ok", false)):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": str(air_decl.get("reason", ""))}
		for _i in air_count:
			var air: Dictionary = state.resolve_air_strike(side, target)
			if air.is_empty() or not bool(air.get("ok", false)):
				continue
			resolved += 1
			_queue_shot_choices(air, target)
	return {"ok": resolved > 0, "error": Proto.ERR_ILLEGAL if resolved == 0 else ""}


## 1.6b/1.6e：炮击先宣布、后结算，给德军的插入空袭留出掷骰前的反应窗。
## 这里只登记炮兵与同批空袭，不掷骰；结算由行动方再发 barrage_resolve。
func _do_barrage_begin(side: String, payload: Dictionary) -> Dictionary:
	if not pending_barrage.is_empty():
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "先结算已宣布的炮击"}
	var phase := int(state.phase)
	if phase != GameState.Phase.BARRAGE and phase != GameState.Phase.PRE_BARRAGE:
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "当前不是炮击阶段"}
	var target := str(payload.get("target", ""))
	var parsed: Dictionary = _barrage_parse_units(payload.get("units", []))
	var onmap: Array = parsed["onmap"]
	var offmap: Array = parsed["offmap"]
	var has_air := int(parsed["air"]) > 0
	if onmap.is_empty() and offmap.is_empty() and not has_air:
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "没有可宣布的炮兵或空袭"}
	if has_air and state.air_committed_left(target) <= 0 \
			and not state.air_targets(side).has(target):
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "空袭无法加入此炮击"}
	var declared: Dictionary = state.declare_barrage(target, onmap,
		side if has_air else "")
	if declared.is_empty() or not bool(declared.get("ok", false)):
		return {"ok": false, "error": Proto.ERR_ILLEGAL,
			"detail": str(declared.get("reason", ""))}
	if has_air:
		var air_decl: Dictionary = state.declare_air_strike(side, target,
			int(parsed["air"]), bool(parsed["airBreakdown"]))
		if air_decl.is_empty() or not bool(air_decl.get("ok", false)):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": str(air_decl.get("reason", ""))}
	var display_units: Array = []
	for raw in declared.get("uids", onmap):
		var uid := str(raw)
		if not display_units.has(uid):
			display_units.append(uid)
	for raw in offmap:
		var oid := str(raw)
		if not display_units.has(oid):
			display_units.append(oid)
	pending_barrage = {
		"side": side,
		"target": target,
		"picks": (parsed["picks"] as Array).duplicate(),
		"units": display_units,
		"air": int(parsed["air"]),
		"airBreakdown": bool(parsed["airBreakdown"]),
		"turn": int(state.turn),
		"phase": str(state.phase_key()),
	}
	var ev := "%s 已宣布炮击 %s（炮兵 %d%s，尚未结算）" % [
		state.side_name(side), target, display_units.size(),
		("、空袭 %d 枚" % int(parsed["air"])) if has_air else ""]
	state.log_event(ev)
	return {"ok": true, "events": [ev], "pending": pending_barrage.duplicate(true)}


func _do_barrage_resolve(side: String) -> Dictionary:
	if pending_barrage.is_empty():
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "没有已宣布的炮击"}
	if side != str(pending_barrage.get("side", "")):
		return {"ok": false, "error": Proto.ERR_WRONG_SEAT}
	if not interrupt.is_empty():
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "对手正在插入空袭"}
	if int(state.turn) != int(pending_barrage.get("turn", -1)) \
			or state.phase_key() != str(pending_barrage.get("phase", "")):
		pending_barrage = {}
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "炮击宣布已过期"}
	var target := str(pending_barrage.get("target", ""))
	var picks: Array = (pending_barrage.get("picks", []) as Array).duplicate()
	var resolved := 0
	for raw in picks:
		var id := str(raw)
		var r: Dictionary
		if id == "air_strike" or id.begins_with("air_strike#"):
			r = state.resolve_air_strike(side, target)
		elif state.offmap != null and state.offmap.has_method("find") \
				and not state.offmap.find(id).is_empty():
			r = state.offmap_fire(id, target)
		else:
			r = state.resolve_barrage(id, target)
		if r.is_empty() or not bool(r.get("ok", false)):
			continue
		resolved += 1
		_queue_shot_choices(r, target)
	pending_barrage = {}
	var ev := "%s 炮击 %s 结算：%d 发" % [state.side_name(side), target, resolved]
	state.log_event(ev)
	return {"ok": true, "events": [ev], "resolved": resolved}


func _barrage_parse_units(units: Array) -> Dictionary:
	var picks: Array = []
	var onmap: Array = []
	var offmap: Array = []
	var air_regular := 0
	var air_breakdown := 0
	for raw in units:
		var id := str(raw)
		picks.append(id)
		if id == "air_strike" or id.begins_with("air_strike#"):
			if id.contains("#b"):
				air_breakdown += 1
			else:
				air_regular += 1
		elif state.offmap != null and state.offmap.has_method("find") \
				and not state.offmap.find(id).is_empty():
			offmap.append(id)
		else:
			onmap.append(id)
	return {
		"picks": picks, "onmap": onmap, "offmap": offmap,
		"air": air_regular + air_breakdown,
		"airBreakdown": air_breakdown > 0,
	}


## 空袭独立入口：1.9 先点名整批，再逐枚结算。客户端把枚数和拆分子标记一并
## 交来；已有点名批次时只需 target，由裁判继续结算剩余枚数。
func _do_air_strike(side: String, payload: Dictionary) -> Dictionary:
	var target := str(payload.get("target", ""))
	var count := int(payload.get("count", 1))
	var breakdown := bool(payload.get("breakdown", false))
	if state.air_committed_left(target) <= 0:
		var declared: Dictionary = state.declare_air_strike(side, target, count, breakdown)
		if declared.is_empty() or not bool(declared.get("ok", false)):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": str(declared.get("reason", ""))}
	var air: Dictionary = state.resolve_air_strike(side, target)
	if air.is_empty() or not bool(air.get("ok", false)):
		return {"ok": false, "error": Proto.ERR_ILLEGAL,
			"detail": str(air.get("reason", ""))}
	_queue_shot_choices(air, target)
	_close_interrupt_if_spent(side)
	return {"ok": true}


## 1.9b 空袭拆分：只在本人增援阶段决定一次，由裁判落账。
func _do_air_split(side: String, payload: Dictionary) -> Dictionary:
	var count := int(payload.get("count", 0))
	var split: Dictionary = state.declare_air_split(side, count)
	if split.is_empty() or not bool(split.get("ok", false)):
		return {"ok": false, "error": Proto.ERR_ILLEGAL,
			"detail": str(split.get("reason", ""))}
	return {"ok": true}


func _queue_shot_choices(r: Dictionary, target: String) -> void:
	var kill: Dictionary = r.get("kill", {})
	if kill is Dictionary and kill.get("choice", {}) is Dictionary \
			and not (kill.get("choice", {}) as Dictionary).is_empty():
		_queue_step_pending({"slot": "kill", "pending": kill["choice"], "target": target})
	var step_choice = r.get("step_choice", null)
	if step_choice is Dictionary and not (step_choice as Dictionary).is_empty():
		_queue_step_pending({"slot": "step", "pending": step_choice, "target": target})


func _queue_step_pending(entry: Dictionary) -> void:
	# 一次炮击可能同时产生多门炮的击杀/减损选择；不能用一个字段互相覆盖。
	if step_pending.is_empty():
		step_pending = entry
	else:
		step_queue.append(entry)


func _advance_step_pending() -> void:
	step_pending = {}
	if not step_queue.is_empty():
		step_pending = step_queue.pop_front()


## FJ 等作品专规的主动作：护送/黄金/重组/卡车上下车/持续炮击/撤离。
## 裁判只接受白名单动作；动作自身的规则校验仍在作品层完成。
func _do_rule_action(side: String, payload: Dictionary) -> Dictionary:
	if state.profile == null or not state.profile.has_method("apply_rule_action"):
		return {"ok": false, "error": Proto.ERR_UNSUPPORTED,
			"detail": "本作品没有联机专规动作"}
	if side != str(state.active_side):
		return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
			"detail": "现在不是你的行动阶段"}
	var uid := str(payload.get("uid", ""))
	var op := str(payload.get("op", ""))
	var item := str(payload.get("item", ""))
	if op == "placeStanding":
		var fire = state.profile.get("fire_support")
		if fire == null:
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": "本作品没有持续炮击规则"}
		var placed: Dictionary = fire.place_standing(uid, item)
		if not bool(placed.get("ok", false)):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": str(placed.get("reason", "不能在此布设持续炮击"))}
		_queue_shot_choices(placed, item)
		return {"ok": true}
	var action := {"id": op, "uid": uid}
	var upgrade := str(payload.get("upgrade", ""))
	if op == "evacuate":
		if item != "":
			return {"ok": false, "error": Proto.ERR_BAD_PAYLOAD}
	else:
		# 作品层菜单动作带展示标签等字段，按与界面同一份合法动作表重建，
		# 不能只把裁判收到的裸字段塞进去（否则重组/卡车会因字典不等被判非法）。
		if not state.profile.has_method("unit_rule_actions"):
			return {"ok": false, "error": Proto.ERR_UNSUPPORTED,
				"detail": "本作品没有联机专规动作"}
		var picked: Dictionary = {}
		for cand in state.profile.unit_rule_actions(state, uid, item, []):
			if not cand is Dictionary or cand.has("engineerKind"):
				continue
			if str((cand as Dictionary).get("id", "")) != op \
					or str((cand as Dictionary).get("uid", "")) != uid \
					or str((cand as Dictionary).get("item", "")) != item \
					or str((cand as Dictionary).get("upgrade", "")) != upgrade:
				continue
			picked = cand
			break
		if picked.is_empty():
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": "该专规行动当前不可用"}
		action = picked.duplicate(true)
	state.notice = ""
	if not bool(state.profile.apply_rule_action(state, action)):
		return {"ok": false, "error": Proto.ERR_ILLEGAL,
			"detail": str(state.notice) if str(state.notice) != "" else "该专规行动当前不可用"}
	return {"ok": true}


## 作品层工兵作业（FJ 2.9 运河桥等）：客户端只报“哪名工兵、哪种作业、点哪格”，
## 裁判按自己的工兵候选重新校验格边并结算。
func _do_engineer(side: String, payload: Dictionary) -> Dictionary:
	if state.profile == null or not state.profile.has_method("engineer_candidates") \
			or not state.profile.has_method("engineer_apply"):
		return {"ok": false, "error": Proto.ERR_UNSUPPORTED,
			"detail": "本作品没有联机工兵作业"}
	var uid := str(payload.get("uid", ""))
	var kind := str(payload.get("kind", ""))
	var hx := str(payload.get("hex", ""))
	if kind == "setup_ferry":
		if not state.setup_active or side != str(state.setup_side):
			return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
				"detail": "现在不是你的初设阶段"}
	else:
		if side != str(state.active_side):
			return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
				"detail": "现在不是你的行动阶段"}
		if int(state.phase) != GameState.Phase.MOVEMENT:
			return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "工兵作业只在移动阶段"}
	var cands: Array = state.profile.engineer_candidates(state, uid, kind)
	var chosen: Dictionary = {}
	for raw in cands:
		if raw is Dictionary and str((raw as Dictionary).get("hex", "")) == hx:
			chosen = raw
			break
	if chosen.is_empty():
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "这里没有可以作业的格边"}
	var uname := str(state.unit_name(uid))
	var eng := {"side": side, "kind": kind, "uid": uid, "hex": hx, "unitName": uname}
	if kind == "ferry_down":
		if not state.take_down_ferry(int(chosen.get("index", -1)), hx, uid):
			return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "撤不了这处渡口"}
		return {"ok": true, "engineer": eng}
	var spans: Array = chosen.get("spans", [])
	var applied: Dictionary = state.profile.engineer_apply(state, uid, spans, kind)
	if not bool(applied.get("handled", false)):
		return {"ok": false, "error": Proto.ERR_ILLEGAL,
			"detail": str(applied.get("reason", "这里不能作业"))}
	if not bool(applied.get("ok", false)):
		return {"ok": false, "error": Proto.ERR_ILLEGAL,
			"detail": str(applied.get("reason", "这里不能作业"))}
	if kind == "bridge":
		eng["built"] = bool(applied.get("built", false))
		eng["roll"] = int(applied.get("roll", 0))
	elif kind == "ferry" or kind == "setup_ferry":
		var banks: Array = chosen.get("banks", [])
		if banks.is_empty():
			for sp in spans:
				for x in sp:
					var sx := str(x)
					if not banks.has(sx):
						banks.append(sx)
		eng["fullHex"] = bool(chosen.get("full_hex", false)) or spans.size() >= 2
		eng["banks"] = banks
	return {"ok": true, "engineer": eng}


## AFB 1.11 补充兵：抽死杯、放待放栏、回栏重放、补满/撤销全部由裁判改状态，
## 客机只提交意图并拿回本席专属的补充兵视图。
func _do_replacement(side: String, kind: String, payload: Dictionary) -> Dictionary:
	var prof = state.profile
	if prof == null or not prof.has_method("replacement_left"):
		return {"ok": false, "error": Proto.ERR_UNSUPPORTED,
			"detail": "本作品没有联机补充兵流程"}
	if int(state.phase) != GameState.Phase.REINFORCEMENT \
			or state.setup_active or state.dz_active:
		return {"ok": false, "error": Proto.ERR_ILLEGAL,
			"detail": "当前不是增援阶段补充兵窗口"}
	if side != str(state.active_side):
		return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
			"detail": "现在不是你的行动阶段"}
	var uid := str(payload.get("uid", ""))
	var r: Dictionary = {}
	match kind:
		"repl_draw":
			if not prof.has_method("replacement_draw_all"):
				return {"ok": false, "error": Proto.ERR_UNSUPPORTED}
			r = prof.replacement_draw_all(state, side)
		"repl_place":
			if not prof.has_method("replacement_place_drawn"):
				return {"ok": false, "error": Proto.ERR_UNSUPPORTED}
			r = prof.replacement_place_drawn(state, side, uid, str(payload.get("hex", "")))
		"repl_return":
			if not prof.has_method("replacement_return_drawn"):
				return {"ok": false, "error": Proto.ERR_UNSUPPORTED}
			r = prof.replacement_return_drawn(state, side, uid)
		"repl_flip":
			if not prof.has_method("replacement_flip"):
				return {"ok": false, "error": Proto.ERR_UNSUPPORTED}
			r = prof.replacement_flip(state, side, uid)
		"repl_undo_flip":
			if not prof.has_method("replacement_undo_flip"):
				return {"ok": false, "error": Proto.ERR_UNSUPPORTED}
			if prof.has_method("replacement_is_placed") \
					and bool(prof.replacement_is_placed(state, side, uid)):
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": "刚放下的算子请回栏重放，不能按补满撤销"}
			r = prof.replacement_undo_flip(state, side, uid)
	if not bool((r as Dictionary).get("ok", false)):
		return {"ok": false, "error": Proto.ERR_ILLEGAL,
			"detail": str((r as Dictionary).get("reason", "规则不接受这一步"))}
	return {"ok": true}


func _do_end_phase(side: String) -> Dictionary:
	var prof = state.profile
	if int(state.phase) == GameState.Phase.REINFORCEMENT \
			and not state.setup_active and not state.dz_active and prof != null:
		if prof.has_method("replacement_need_choice") \
				and bool(prof.replacement_need_choice(state, side)):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": "本回合还有补充兵没有用（1.11）"}
		if prof.has_method("air_breakdown_limit") and state.barrage != null \
				and state.air_remaining(side) > 0 and state.air_split_max(side) > 0 \
				and not bool(state.barrage.air_split_set.get(side, false)):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": "先用空军按钮决定空袭拆分（1.9b）"}
	var before := [int(state.turn), int(state.phase), str(state.active_side)]
	state.notice = ""
	state.end_phase()
	var moved := int(state.turn) != int(before[0]) \
		or int(state.phase) != int(before[1]) \
		or str(state.active_side) != str(before[2])
	if not moved and str(state.notice) != "":
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": str(state.notice)}
	return {"ok": true}


# ---------------------------------------------------------------- 待选刷新

func _refresh_decision() -> void:
	var prev := decision
	decision = {}
	if not combat.is_empty():
		Flow.settle_combat(state, combat)
		if Flow.combat_done(combat):
			combat = {}
	var d: Dictionary = Flow.board_decision(state, step_pending.get("pending", {}))
	if d.is_empty() and not combat.is_empty():
		d = Flow.combat_decision(state, combat)
	if d.is_empty() and not step_pending.is_empty():
		d = Flow.step_loss_decision(step_pending.get("pending", {}))
		if not d.is_empty():
			var pending: Dictionary = step_pending.get("pending", {})
			if str(pending.get("chooser", "target")) == "firing":
				var recorded := str(pending.get("side", ""))
				d["owner"] = recorded if recorded != "" else str(state.active_side)
			else:
				d["owner"] = _candidate_side(pending.get("candidates", []))
	# 推进阶段没有可推进的部队时直接收束，不把战斗挂住。
	if d.is_empty() and not combat.is_empty() \
			and str(combat.get("stage", "")) == Flow.ST_ADVANCE:
		combat = {}
	if d.is_empty():
		return
	# 同一项待选在重连/重发后必须保持同一个 decisionId：只换局面不换身份。
	if not prev.is_empty() and _same_decision(prev, d):
		d["id"] = str(prev.get("id", ""))
		d["seq"] = int(prev.get("seq", seq))
		decision = d
		return
	decision_counter += 1
	d["id"] = "%s-%d" % [match_id, decision_counter]
	d["seq"] = seq
	decision = d


func _same_decision(a: Dictionary, b: Dictionary) -> bool:
	if str(a.get("kind", "")) != str(b.get("kind", "")):
		return false
	if str(a.get("owner", "")) != str(b.get("owner", "")):
		return false
	if str(a.get("stage", "")) != str(b.get("stage", "")):
		return false
	return Proto.digest(a.get("options", {})) == Proto.digest(b.get("options", {}))


func _candidate_side(cands: Array) -> String:
	for raw in cands:
		if state.is_alive(str(raw)):
			return str(state.unit_side(str(raw)))
	if not cands.is_empty():
		return str(state.unit_side(str(cands[0])))
	return ""


## 发给某个席位看的待选：只有归属方能拿到选项，对手只看等待信息。
func _public_decision(seat: String) -> Dictionary:
	if decision.is_empty():
		return {}
	var out := {"id": str(decision.get("id", "")),
		"kind": str(decision.get("kind", "")),
		"owner": str(decision.get("owner", "")),
		"seq": int(decision.get("seq", seq))}
	var owner_seat := side_seat(str(decision.get("owner", "")))
	if owner_seat == seat:
		out["options"] = decision.get("options", {})
		if decision.has("stage"):
			out["stage"] = decision.get("stage")
		out["mine"] = true
	else:
		out["mine"] = false
	return out


# ---------------------------------------------------------------- 视图

## 本席可见局面：只给动态事实，不给随机数、命令回执与对手私有选项。
## 战斗掷骰已经落账、但战果还没选完时，双方都需要看到同一组骰子和阶段。
## 不把 plan 里的选择回执给对手，只给公开的战果。
func _public_combat() -> Dictionary:
	if combat.is_empty():
		return {}
	var d: Dictionary = combat.get("d", {})
	if d.is_empty():
		return {}
	return {
		"stage": str(combat.get("stage", "")),
		"target": str(d.get("target", "")),
		"overrun": bool(d.get("overrun", false)),
		"d": d.duplicate(true),
	}


func view_for(seat: String) -> Dictionary:
	var side := seat_side(seat)
	var units := {}
	for uid in state.unit_state:
		if not state.is_alive(str(uid)):
			continue
		var st: Dictionary = state.unit_state[uid]
		units[str(uid)] = {
			"hex": str(st.get("hex", "")),
			"side": str(state.unit_side(str(uid))),
			"controller": str(st.get("controller", state.unit_def(str(uid)).get("side", ""))),
			"faceBack": bool(st.get("face_back", false)),
			"stepLost": bool(st.get("step_loss", false)),
			"dg": bool(st.get("dg", false)),
			"moved": bool(st.get("moved", false)),
			"attacked": bool(st.get("attacked", false)),
			"exited": bool(st.get("exited", false)),
			"oos": bool(st.get("oos", false)),
			"disordered": bool(st.get("disordered", false)),
			"defended": bool(st.get("defended", false)),
			"defendExempt": bool(st.get("defend_exempt", false)),
			"startInEzoc": bool(st.get("start_in_ezoc", false)),
			"mpSpent": float(st.get("mp_spent", 0.0)),
			"barragedTurn": int(st.get("barraged_turn", -1)),
			"airDroppedTurn": int(st.get("air_dropped_turn", -1)),
			"entryTurn": int(st.get("entry_turn", -1)),
			"noMoveTurn": int(st.get("no_move_turn", -1)),
			"roadMarched": bool(st.get("road_marched", false)),
			"airMoves": int(st.get("air_moves", 0)),
			"stadiumJumper": bool(st.get("stadium_jumper", false)),
		}
	var vp: Dictionary = {}
	if bool(state.game_over):
		vp = state.compute_vp()
	return {
		"matchId": match_id,
		"seq": seq,
		"seat": seat,
		"side": side,
		"turn": int(state.turn),
		"phase": int(state.phase),
		"phaseName": str(state.phase_name()),
		"activeSide": str(state.active_side),
		"activeName": str(state.side_name(str(state.active_side))),
		"weather": str(state.weather),
		"gameOver": bool(state.game_over),
		"units": units,
		"control": state.control.duplicate(),
		"setup": {
			"active": bool(state.setup_active),
			"side": str(state.setup_side),
			"groups": state.setup_groups.duplicate(true),
			"selected": int(state.setup_selected),
			"selectedUnit": str(state.setup_selected_unit),
			"selectedUnits": state.setup_selected_units.duplicate(),
			"placed": int(state.setup_placed_units),
			"sideConfirmed": state.setup_side_confirmed.duplicate(true),
			"remaining": int(state.setup_remaining_groups(str(state.setup_side))),
		},
		"combat": _public_combat(),
		"decision": _public_decision(seat),
		"interrupt": interrupt.duplicate(true),
		"pendingBarrage": _public_pending_barrage(),
		# 客机仍用本地 GameState 做面板预判；弹药、炮击计数、增援批次和
		# 空袭余量都是裁判会推进的公开动态层，不能只靠客户端初始局面。
		"ammo": state.ammo.duplicate(true),
		"barrage": state.barrage.snapshot() if state.barrage != null else {},
		"reinfDue": state.due_reinforcements.duplicate(true),
		"reinf": _public_reinf(side),
		"air": NetAirdrop.view_for(state, side, last_air),
		"lastEngineer": last_engineer.duplicate(true),
		"work": _view_work(seat),
		"vp": vp,
	}


## FJ 的专规动态层（战俘护卫、黄金、卡车载员、持续炮击、运河桥、桥控等）
## 不是通用单位字段；镜像给双方，客户端才能用同一套专规菜单和盘面提示。
func _view_work(seat: String = "") -> Dictionary:
	var side := seat_side(seat) if seat != "" else ""
	if str(work_id) == "autumn-for-barbarossa":
		if state.profile != null and state.profile.has_method("replacement_net_view"):
			return {"workState": state.profile.public_work_state(),
				"replacement": state.profile.replacement_net_view(state, side)}
		return {}
	if str(work_id) == "it-never-snows":
		# INS 的胜负与终局面板会读逐回合 VP 账、撤出日志、增援日志和损失表；
		# 这些是裁判推进出来的公开动态层，客机镜像必须拿到，否则终局
		# compute_vp() 会按本地空账重算出与裁判不同的比分/理由。
		return {
			"vpLedger": state.vp_ledger.duplicate(true),
			# 1.8a 会师记录决定空降师此后用哪条补给线。
			"workState": state.profile.capture_work_state() \
				if state.profile != null and state.profile.has_method("capture_work_state") else {},
			"eliminated": state.eliminated.duplicate(true),
			"exitLog": state.exit_log.duplicate(true),
			"reinforcementLog": state.reinforcement_log.duplicate(true),
			# INS 1.15：渡口、桥接单位的桥、浮桥就位与爆桥状态都改格边通行；
			# 客机做移动预判、补给迹线、工兵候选和盘面标记都依赖这些公开动态。
			"engineerWorks": state.engineer_works.duplicate(true),
			"bridges": state.bridges.duplicate(true),
			"pontoonReady": bool(state.pontoon_ready),
			"ferryCrossings": state.ferry_crossings.duplicate(true),
			"bridgeQueue": state.bridge_queue.duplicate(true),
		}
	if str(work_id) == "rostov-41":
		# 罗斯托夫胜负读进入分（entered）、德军损失（eliminated）和
		# “曾同时控制”记录（_coheld）；全部由裁判算好下发，客机才能
		# 在新胜利条件详情窗里显示与裁判一致的当前比分。
		return {
			"entered": state.entered.duplicate(true),
			"eliminated": state.eliminated.duplicate(true),
			"workState": state.profile.capture_work_state() \
				if state.profile != null and state.profile.has_method("capture_work_state") else {},
		}
	if str(work_id) != "fallschirmjaeger":
		return {}
	var ledger := {}
	for key in ["pow", "goldCarrier", "truckStart", "truckLoads", "unloadedPassengers",
			"reorganized", "adHocAwardsSpent", "shipWithdrawals", "unloadedMunitions",
			"destroyedRefinery", "fjEngineer", "fjFire", "bridgeApproaches", "bridgeControl"]:
		if not state.vp_ledger.has(key):
			continue
		var value = state.vp_ledger[key]
		if value is Dictionary or value is Array:
			ledger[key] = value.duplicate(true)
		else:
			ledger[key] = value
	return {
		"vpLedger": ledger,
		"engineerWorks": state.engineer_works.duplicate(true),
		"eliminated": state.eliminated.duplicate(true),
		"exitLog": state.exit_log.duplicate(true),
	}


## 增援入场窗复用单人界面：只把「是否停窗 + 本回合待处理组」发给归属方，
## 客机凭同一份 GameState 自带的地图/单位定义渲染出与单机相同的窗口。
func _public_reinf(side: String) -> Dictionary:
	var mine := side != "" and side == str(state.active_side)
	if not mine or not bool(state.reinforcement_hold_pending):
		return {"hold": false, "choices": []}
	return {
		"hold": true,
		"choices": state.reinforcement_choices.duplicate(true),
	}


func _public_pending_barrage() -> Dictionary:
	if pending_barrage.is_empty():
		return {}
	return {
		"side": str(pending_barrage.get("side", "")),
		"target": str(pending_barrage.get("target", "")),
		"units": (pending_barrage.get("units", []) as Array).duplicate(),
		"picks": (pending_barrage.get("picks", []) as Array).duplicate(),
		"air": int(pending_barrage.get("air", 0)),
		"airBreakdown": bool(pending_barrage.get("airBreakdown", false)),
	}


func _broadcast(base: Dictionary) -> Dictionary:
	var out := {}
	for s in seats:
		out[s] = base.duplicate(true)
		out[s]["view"] = view_for(s)
		out[s]["viewDigest"] = Proto.digest(out[s]["view"])
		out[s]["decision"] = _public_decision(s)
	return out


# ---------------------------------------------------------------- 存档

func snapshot() -> Dictionary:
	return {
		"format": 1,
		"matchId": match_id,
		"workId": work_id,
		"scenarioId": scenario_id,
		"seedValue": str(int(seed_value)),
		"content": content.duplicate(true),
		"seats": seats.duplicate(),
		"seq": seq,
		"decisionCounter": decision_counter,
		"combat": combat.duplicate(true),
		"stepPending": step_pending.duplicate(true),
		"stepQueue": step_queue.duplicate(true),
		"decision": decision.duplicate(true),
		"interrupt": interrupt.duplicate(true),
		"pendingBarrage": pending_barrage.duplicate(true),
		"receipts": receipts.duplicate(true),
		"state": _capture_state(),
	}


func _capture_state() -> Dictionary:
	var s: Dictionary = state._capture_state()
	s["setup"] = {
		"active": bool(state.setup_active),
		"side": str(state.setup_side),
		"groups": state.setup_groups.duplicate(true),
		"selected": int(state.setup_selected),
		"selectedUnit": str(state.setup_selected_unit),
		"selectedUnits": state.setup_selected_units.duplicate(),
		"placed": int(state.setup_placed_units),
		"sideConfirmed": state.setup_side_confirmed.duplicate(true),
	}
	s["rng"] = {
		"rng": [str(state.rng.seed), str(state.rng.state)],
		"air": [str(state.air_rng.seed), str(state.air_rng.state)],
		"initiative": [str(state.initiative_rng.seed), str(state.initiative_rng.state)],
		"weather": [str(state.weather_rng.seed), str(state.weather_rng.state)],
		"ammo": [str(state.ammo_rng.seed), str(state.ammo_rng.state)],
	}
	s["seedValue"] = str(int(state.seed_value))
	s["reinf"] = {
		"choices": state.reinforcement_choices.duplicate(true),
		"hold": bool(state.reinforcement_hold_pending),
	}
	s["dz"] = {
		"active": bool(state.dz_active),
		"markers": state.dz_markers.duplicate(true),
		"airdrop": state.airdrop.duplicate(true),
		"side": str(state.dz_side),
		"mode": str(state.dz_mode),
		"selected": str(state.dz_selected),
		"setupHold": bool(state.dz_setup_hold),
		"altMarker": str(state.dz_alt_marker),
		"altOptions": state.dz_alt_options.duplicate(),
		"choice": str(state.dz_choice),
	}
	s["airState"] = {
		"noPoints": bool(state.air_no_points),
		"points": state.air_points.duplicate(),
		"spent": state.air_spent.duplicate(),
		"done": state.air_done.duplicate(true),
		"gliderPending": state.air_glider_pending.duplicate(true),
		"dropSelected": str(state.drop_selected),
	}
	return s


func _restore(snap: Dictionary) -> void:
	if snap.is_empty():
		return
	seq = int(snap.get("seq", seq))
	combat = (snap.get("combat", {}) as Dictionary).duplicate(true)
	step_pending = (snap.get("stepPending", {}) as Dictionary).duplicate(true)
	step_queue = (snap.get("stepQueue", []) as Array).duplicate(true)
	decision = (snap.get("decision", {}) as Dictionary).duplicate(true)
	decision_counter = int(snap.get("decisionCounter", decision_counter))
	interrupt = (snap.get("interrupt", {}) as Dictionary).duplicate(true)
	pending_barrage = (snap.get("pendingBarrage", {}) as Dictionary).duplicate(true)
	receipts = (snap.get("receipts", {}) as Dictionary).duplicate(true)
	var s: Dictionary = snap.get("state", {})
	if s.is_empty():
		return
	state._restore_state(s)
	var setup: Dictionary = s.get("setup", {})
	state.setup_active = bool(setup.get("active", false))
	state.setup_side = str(setup.get("side", ""))
	state.setup_groups = (setup.get("groups", []) as Array).duplicate(true)
	state.setup_selected = int(setup.get("selected", -1))
	state.setup_selected_unit = str(setup.get("selectedUnit", ""))
	state.setup_selected_units = (setup.get("selectedUnits", []) as Array).duplicate()
	state.setup_placed_units = int(setup.get("placed", 0))
	state.setup_side_confirmed = (setup.get("sideConfirmed", {}) as Dictionary).duplicate(true)
	state.seed_value = int(str(s.get("seedValue", seed_value)))
	seed_value = int(state.seed_value)
	var rngs: Dictionary = s.get("rng", {})
	_restore_rng(state.rng, rngs.get("rng", []))
	_restore_rng(state.air_rng, rngs.get("air", []))
	_restore_rng(state.initiative_rng, rngs.get("initiative", []))
	_restore_rng(state.weather_rng, rngs.get("weather", []))
	_restore_rng(state.ammo_rng, rngs.get("ammo", []))
	var reinf: Dictionary = s.get("reinf", {})
	state.reinforcement_choices = (reinf.get("choices", []) as Array).duplicate(true)
	state.reinforcement_hold_pending = bool(reinf.get("hold", false))
	var dz: Dictionary = s.get("dz", {})
	state.dz_active = bool(dz.get("active", false))
	state.dz_markers = (dz.get("markers", []) as Array).duplicate(true)
	state.airdrop = (dz.get("airdrop", {}) as Dictionary).duplicate(true)
	state.dz_side = str(dz.get("side", ""))
	state.dz_mode = str(dz.get("mode", ""))
	state.dz_selected = str(dz.get("selected", ""))
	state.dz_setup_hold = bool(dz.get("setupHold", false))
	state.dz_alt_marker = str(dz.get("altMarker", ""))
	state.dz_alt_options = (dz.get("altOptions", []) as Array).duplicate()
	state.dz_choice = str(dz.get("choice", ""))
	var air_state: Dictionary = s.get("airState", {})
	state.air_no_points = bool(air_state.get("noPoints", state.air_no_points))
	state.air_points = (air_state.get("points", state.air_points) as Dictionary).duplicate()
	state.air_spent = (air_state.get("spent", state.air_spent) as Dictionary).duplicate()
	state.air_done = (air_state.get("done", {}) as Dictionary).duplicate(true)
	state.air_glider_pending = (air_state.get("gliderPending", {}) as Dictionary).duplicate(true)
	state.drop_selected = str(air_state.get("dropSelected", ""))


func _restore_rng(rng: RandomNumberGenerator, pair) -> void:
	if not pair is Array or (pair as Array).size() < 2:
		return
	rng.seed = int(str(pair[0]))
	rng.state = int(str(pair[1]))


func _persist() -> Dictionary:
	if store == null:
		return {"ok": true}
	var receipt := {"seq": seq, "decisionId": str(decision.get("id", "")),
		"kind": str(decision.get("kind", ""))}
	return store.append_commit(seq, snapshot(), receipt)


func _trim_receipts() -> void:
	if receipts.size() <= 200:
		return
	var keys: Array = receipts.keys()
	# 丢掉最早提交的：按记录里的 seq 排序后裁掉前 20 条。
	keys.sort_custom(func(a, b): return int(receipts[a].get("seq", 0)) < int(receipts[b].get("seq", 0)))
	for i in mini(20, keys.size()):
		receipts.erase(keys[i])


func _fail(code: String, detail: String = "") -> Dictionary:
	last_error = code
	return {"ok": false, "code": code, "seq": seq,
		"message": Proto.make_rejected(match_id, seq, code, detail)}


# ---------------------------------------------------------------- 恢复入口

## 从磁盘恢复一局：按快照里的作品/剧本/种子重新装配，再覆盖动态状态。
static func resume(store_ref, match_id_text: String) -> Dictionary:
	var loaded: Dictionary = store_ref.load_latest()
	if not bool(loaded.get("ok", false)):
		return {"ok": false, "error": "没有可恢复的存档"}
	if int(loaded.get("damaged", 0)) > 0:
		return {"ok": false, "error": "对局日志中间损坏，已隔离", "code": Proto.ERR_STORE_FAILED}
	if int(loaded.get("truncated", 0)) > 0:
		# 崩溃可能留下半行或校验失败的行。先截到最后一个有效记录，再允许后续追加，
		# 否则新记录会写在这段坏尾巴之后，下次载入永远看不到。
		var repaired: Dictionary = store_ref.repair_log(int(loaded.get("validLines", 0)))
		if not bool(repaired.get("ok", false)):
			return {"ok": false, "error": "日志尾部修复失败", "code": Proto.ERR_STORE_FAILED,
				"detail": str(repaired.get("error", ""))}
	var snap: Dictionary = loaded.get("snapshot", {})
	if snap.is_empty():
		return {"ok": false, "error": "存档为空"}
	var resume_gate: Dictionary = NetCaps.scenario_gate(str(snap.get("workId", "")),
		str(snap.get("scenarioId", "")))
	if not bool(resume_gate.get("ok", false)):
		return {"ok": false, "error": str(resume_gate.get("reason", "本剧本未开放联机")),
			"code": Proto.ERR_UNSUPPORTED}
	var game := GameState.new()
	if not game.load_work(str(snap.get("workId", "")), str(snap.get("scenarioId", "")),
			int(str(snap.get("seedValue", 0)))):
		return {"ok": false, "error": "作品包缺失或版本不符"}
	var saved_content = snap.get("content", {})
	if saved_content is Dictionary and not (saved_content as Dictionary).is_empty():
		var now_content := Manifest.build(str(snap.get("workId", "")),
			str(snap.get("scenarioId", "")))
		var diff := Manifest.diff(saved_content, now_content)
		if not diff.is_empty():
			return {"ok": false, "error": "作品内容与存档不同：%s" %
				", ".join(diff.slice(0, 4)), "code": Proto.ERR_PACK_MISMATCH,
				"diff": diff}
	var session := MatchSession.new()
	session.match_id = match_id_text
	session.store = store_ref
	session.state = game
	session._restore(snap)
	# 进程崩溃/重启后插入方已不在原会话里，不能把行动方永久锁在旧插入态。
	session.interrupt = {}
	session.seats = (snap.get("seats", {}) as Dictionary).duplicate()
	session.work_id = str(snap.get("workId", ""))
	session.scenario_id = str(snap.get("scenarioId", ""))
	session.content = (snap.get("content", {}) as Dictionary).duplicate(true)
	if session.content.is_empty():
		session.content = Manifest.build(session.work_id, session.scenario_id)
	session._refresh_decision()
	return {"ok": true, "session": session, "seq": int(loaded.get("seq", 0)),
		"truncated": int(loaded.get("truncated", 0))}
