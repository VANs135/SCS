class_name MatchSession
extends RefCounted

const Proto = preload("res://scripts/net/protocol.gd")
const Manifest = preload("res://scripts/net/content_manifest.gd")
const Flow = preload("res://scripts/core/decision_flow.gd")
const NetCaps = preload("res://scripts/net/net_caps.gd")
const NetAirdrop = preload("res://scripts/net/airdrop_net.gd")
const AiCommanderScript = preload("res://scripts/ai/ai_commander.gd")

## 单盘裁判：一条命令队列、任意席位数（每方 1–4）、一个序号。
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
var seats := {}                 # seatId -> side（a/a2/a3/a4、b/b2/b3/b4，1V1 只用 a/b）
var ai_sides := {}              # side -> 难度；联机 PVE 时由裁判进程代打，不进 seats
var _ai := {}                   # side -> AiCommander（运行期对象，不进快照）
var _ai_turn_mark := {}         # side -> 已 begin_half_turn 的半回合标记
var _ai_stalled := false
## AI 批处理状态：批内只推进权威状态，批末统一落盘/投影/广播。
var _ai_batch_depth := 0
var _ai_batch_events: Array = []
var _ai_batch_acted := false
var _ai_batch_boundary := false
## 玩家批量命令事务：批内逐条规则执行，批边界统一落盘/投影/广播。
const CMD_BATCH_MAX := 16
var _cmd_batch_depth := 0
var ai_report := ""             # AI 上一手报告（与单机 _ai_turn 结束时的 ai.report() 同口径）
var ai_report_seq := -1         # 写入 ai_report 那次提交的序号（客机据此只提示一次）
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
## 本笔命令/答复/AI 拍子期间权威局面发出的 fx_event，随 committed 下发给客机回放。
var _fx_buf: Array = []
var store = null                # NetMatchStore 或 null（纯内存测试）
var last_error := ""
## 已随 committed 发给客席的累计公共战报条数（对齐 state.log_total，不受 200 行窗口裁剪影响）。
## 客机不再只拿到裁判事件摘要，而是按增量补齐 state.log_lines，导出的战报才与主机一致。
var _log_sent := 0
## 已在 HELLO 里声明支持紧凑视图的席位：只发非默认单位字段、非初设期不发初设分组。
## 未声明的席位（旧客端）仍收完整视图，混版时不丢字段。
var slim_seats := {}
## 已在 HELLO 里声明支持增量视图补丁的席位。
var delta_seats := {}
## 已在 HELLO 里声明支持批量事务回执（seqFrom/seqTo 区间）的席位。
var batch_seats := {}
## 每席最近一次实际下发的本席视图基线：seat -> {seq, compact, view}。
## 只对 delta_seats 保存；welcome/resync 后由 note_welcome 重置。
var _last_sent_views := {}
## 紧凑视图常规回执：上一次随回执下发的增援批次签名（按紧凑标记分桶）。
## 未变化的 due_reinforcements 不再每笔重复下发；客机 ViewMirror 缺键时保留本地值。
var _reinf_due_sent := {}
## 多人同方阶段锁定：同方多席时，点「结束阶段」只把本席记为已锁定，
## 再点取消；本方全部席位都锁定才真正推进阶段。单席本方保持原行为。
var phase_locks := {}
var _phase_lock_key := ""
## 房主 DirectHost 巡检同步的掉线席位；掉线席不阻塞同方阶段锁定。
var offline_seats := {}
## 掉线席位在重新 welcome 前不再生成 committed 投影，也不保留旧增量基线；
## 重连直接发最新全量 welcome，避免离线期间堆积无用的逐笔补丁。
var needs_resync_seats := {}


## 新局：state 必须是已 load_work 的实例。返回开局快照是否写成功。
func setup_new(game_state, seat_map: Dictionary, store_ref = null,
		work: String = "", scenario: String = "", ai_map: Dictionary = {}) -> Dictionary:
	state = game_state
	if not state.fx_event.is_connected(_on_state_fx):
		state.fx_event.connect(_on_state_fx)
	_fx_buf.clear()
	seats = seat_map.duplicate()
	ai_sides = ai_map.duplicate()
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
	_last_sent_views.clear()
	_ai_turn_mark = {}
	_ai_stalled = false
	_ai_batch_depth = 0
	_ai_batch_events = []
	_ai_batch_acted = false
	_ai_batch_boundary = false
	_init_ai_drivers()
	_refresh_decision()
	_log_sent = int(state.log_total)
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


## 同一方的全部席位（多人同方 4V4：a/a2/a3/a4 或 b/b2/b3/b4）。
func side_seats(side: String) -> Array:
	var out: Array = []
	for s in seats:
		if str(seats[s]) == side:
			out.append(str(s))
	out.sort()
	return out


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
	if type == Proto.T_COMMAND_BATCH:
		return _handle_command_batch(msg, seat)
	return _fail(Proto.ERR_UNKNOWN_TYPE)


func _handle_command_batch(msg: Dictionary, seat: String) -> Dictionary:
	var expected := int(msg.get("expectedSeq", -1))
	if expected != seq:
		return _fail(Proto.ERR_STALE_SEQ if expected < seq else Proto.ERR_FUTURE_SEQ)
	if bool(state.game_over):
		return _fail(Proto.ERR_MATCH_OVER)
	if not decision.is_empty():
		return _fail(Proto.ERR_ILLEGAL, "还有待选事项未完成")
	var raw_list = msg.get("commands", [])
	if not raw_list is Array or (raw_list as Array).is_empty():
		return _fail(Proto.ERR_BAD_PAYLOAD)
	var cmds: Array = []
	for raw in (raw_list as Array):
		if not raw is Dictionary:
			return _fail(Proto.ERR_BAD_ENVELOPE)
		var d: Dictionary = raw
		cmds.append({
			"commandId": str(d.get("commandId", "")),
			"kind": str(d.get("kind", "")),
			"payload": d.get("payload", {}),
		})
	return execute_batch(seat, cmds)


## 玩家批量事务：同一席位一次提交多条命令，批内逐条走规则校验与回执，
## 批边界只落盘/投影/广播一次；任一条失败整批回滚；命中决策/战斗/待选/阶段/
## 终局/撤回/投降等边界立即截断并返回 executed/remaining，由客户端按边界补发。
func execute_batch(seat: String, commands: Array) -> Dictionary:
	if commands.is_empty() or commands.size() > CMD_BATCH_MAX:
		return _fail(Proto.ERR_BAD_PAYLOAD)
	if not seats.has(seat):
		return _fail(Proto.ERR_NOT_JOINED)
	if bool(state.game_over):
		return _fail(Proto.ERR_MATCH_OVER)
	if not decision.is_empty():
		return _fail(Proto.ERR_ILLEGAL, "还有待选事项未完成")
	if _cmd_batch_depth > 0:
		return _fail(Proto.ERR_ILLEGAL)
	var seen_ids := {}
	for raw in commands:
		if not raw is Dictionary:
			return _fail(Proto.ERR_BAD_ENVELOPE)
		var c: Dictionary = raw
		var cid := str(c.get("commandId", ""))
		if cid.length() < 8 or cid.length() > 96:
			return _fail(Proto.ERR_BAD_ENVELOPE)
		if seen_ids.has(cid) or receipts.has(cid):
			return _fail(Proto.ERR_DUP_CONFLICT)
		seen_ids[cid] = true
	var base_seq := seq
	var snap := snapshot()
	var undo_orig: Array = state.undo_stack.duplicate()
	var eng_orig := last_engineer.duplicate(true)
	var air_orig := last_air.duplicate(true)
	var start_turn := int(state.turn)
	var start_phase := int(state.phase)
	var start_active := str(state.active_side)
	_cmd_batch_depth += 1
	_fx_buf.clear()
	var events_all: Array = []
	var executed := 0
	var failed: Dictionary = {}
	var boundary := false
	var boundary_kind := ""
	for idx in commands.size():
		var c2: Dictionary = commands[idx]
		var kind := str(c2.get("kind", ""))
		var msg := Proto.make_command(seat, str(c2.get("commandId", "")), seq, kind,
			c2.get("payload", {}))
		var r: Dictionary = _handle_command(msg, seat)
		if not bool(r.get("ok", false)):
			failed = r
			break
		executed += 1
		var ev = r.get("events", [])
		if ev is Array:
			events_all.append_array(ev)
		if kind in ["end_phase", "setup_confirm", "undo"] \
				or not decision.is_empty() or bool(state.game_over) \
				or int(state.turn) != start_turn or int(state.phase) != start_phase \
				or str(state.active_side) != start_active:
			boundary = true
			boundary_kind = kind
		if boundary and idx < commands.size() - 1:
			break
	_cmd_batch_depth -= 1
	if not failed.is_empty():
		_rollback_cmd_batch(snap, undo_orig, eng_orig, air_orig, base_seq)
		return _fail(str(failed.get("code", Proto.ERR_ILLEGAL)), str(failed.get("detail", "")))
	if executed <= 0:
		return _fail(Proto.ERR_ILLEGAL)
	var persisted := _persist()
	if not bool(persisted.get("ok", false)):
		_rollback_cmd_batch(snap, undo_orig, eng_orig, air_orig, base_seq)
		return _fail(Proto.ERR_STORE_FAILED, str(persisted.get("error", "")))
	if not last_engineer.is_empty():
		last_engineer["seq"] = seq
	if not last_air.is_empty():
		last_air["seq"] = seq
	if boundary and boundary_kind in ["end_phase", "setup_confirm"] and store != null:
		store.write_checkpoint(seq, snapshot())
	var remaining := commands.size() - executed
	var messages: Dictionary = _attach_logs(_committed_for_seats(events_all, false, base_seq))
	for raw_seat in messages.keys():
		var m = messages[raw_seat]
		if m is Dictionary:
			(m as Dictionary)["seqFrom"] = base_seq + 1
			(m as Dictionary)["seqTo"] = seq
			(m as Dictionary)["batchCount"] = executed
			if remaining > 0:
				(m as Dictionary)["remaining"] = remaining
	return {"ok": true, "seq": seq, "seqFrom": base_seq + 1, "seqTo": seq,
		"executed": executed, "boundary": boundary, "remaining": remaining,
		"messages": messages}


func _rollback_cmd_batch(snap: Dictionary, undo_orig: Array, eng_orig: Dictionary,
		air_orig: Dictionary, base_seq: int) -> void:
	_restore(snap)
	state.undo_stack = undo_orig
	last_engineer = eng_orig.duplicate(true)
	last_air = air_orig.duplicate(true)
	seq = base_seq
	_fx_buf.clear()


func _handle_command(msg: Dictionary, seat: String) -> Dictionary:
	if _cmd_batch_depth == 0:
		_fx_buf.clear()
	var in_batch := _cmd_batch_depth > 0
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
		if in_batch:
			return {"ok": true, "seq": seq, "duplicate": true, "events": []}
		# 同一条命令重发：返回当前已提交的结果，不重复结算。
		var dup_events: Array = state.log_lines.slice(maxi(0, state.log_lines.size() - 2))
		return {"ok": true, "seq": seq, "duplicate": true,
			"messages": _attach_logs(_committed_for_seats(dup_events, kind == "undo"))}
	if expected != seq:
		return _fail(Proto.ERR_STALE_SEQ if expected < seq else Proto.ERR_FUTURE_SEQ)
	if bool(state.game_over):
		return _fail(Proto.ERR_MATCH_OVER)
	if not decision.is_empty() and kind != Proto.T_ANSWER:
		# 超堆叠/爆桥/增援这类棋盘待选仍可撤回上一步（撤回会连同待选一起退回）；
		# 战斗/撤退等结算待选期间一律锁住撤回。
		if kind != "undo" or not _undo_pending_decision_ok(side):
			return _fail(Proto.ERR_ILLEGAL, "还有待选事项未完成")
	var check: Dictionary = Proto.validate_payload(kind, payload)
	if not bool(check.get("ok", false)):
		return _fail(str(check.get("error", Proto.ERR_BAD_PAYLOAD)))
	# 已锁定本阶段的席位不能再发起其他动作；再点一次结束阶段/确认初设可取消锁定。
	if kind not in ["end_phase", "setup_confirm"] and _seat_phase_locked(seat):
		return _fail(Proto.ERR_LOCKED, "你已锁定本阶段；再点一次「结束阶段」或「确认初设」可取消锁定")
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
	var before := snapshot() if not in_batch else {}
	var log_total_before := int(state.log_total)
	var before_hex := _unit_hex_map()
	var undo_top: Dictionary = {}
	if kind == "undo" and not state.undo_stack.is_empty():
		undo_top = state.undo_stack[state.undo_stack.size() - 1]
	var apply := _apply_command(kind, side, payload, seat)
	if not bool(apply.get("ok", false)):
		if not in_batch:
			_restore(before)
		return _fail(str(apply.get("error", Proto.ERR_ILLEGAL)),
			str(apply.get("detail", "")))
	_mark_actor_moves(before_hex, side, seat, kind)
	seq += 1
	_ai_stalled = false
	receipts[command_id] = {"seq": seq, "digest": content, "kind": kind}
	_trim_receipts()
	_refresh_decision()
	if not in_batch:
		var persisted := _persist()
		if not bool(persisted.get("ok", false)):
			_restore(before)
			if kind == "undo" and bool(apply.get("ok", false)) and not undo_top.is_empty():
				state.undo_stack.append(undo_top)
			return _fail(Proto.ERR_STORE_FAILED, str(persisted.get("error", "")))
	if not in_batch and (kind == "end_phase" or kind == "setup_confirm"):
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
	var events: Array = []
	if apply.has("events"):
		events = apply.get("events", [])
	elif in_batch:
		var added := int(state.log_total) - log_total_before
		events = state.log_lines.slice(maxi(0, state.log_lines.size() - added)) if added > 0 else []
	else:
		events = state.log_lines.slice(maxi(0, state.log_lines.size() - 3))
	if in_batch:
		return {"ok": true, "seq": seq, "events": events}
	# 每个席位只构造一次本席视图与摘要，不再先 _broadcast 再整表覆盖重算。
	return {"ok": true, "seq": seq,
		"messages": _attach_logs(_committed_for_seats(events, kind == "undo"))}


## 给本笔提交的每个席位消息附上新增公共战报行（只发增量，不重复发历史）。
## 游标用累计条数 state.log_total；即使 log_lines 已被 200 行窗口裁掉旧行，
## 仍能按“本次新增条数”从窗口尾部取出新增行。
func _attach_logs(messages: Dictionary) -> Dictionary:
	if state == null:
		return messages
	var total: int = int(state.log_total)
	# 撤回会缩短战报并补一行「撤回一步」：增量的日志游标只能追加、不能删行，
	# 这一笔改为整份窗口重置，客机才能把被撤掉的旧行一起清掉。
	var has_reset := false
	for raw_seat in messages.keys():
		var raw_msg = messages[raw_seat]
		if raw_msg is Dictionary and (raw_msg as Dictionary).has("logsReset"):
			has_reset = true
			break
	if has_reset:
		_log_sent = total
		return messages
	if _log_sent < 0 or _log_sent > total:
		_log_sent = total
		return messages
	var delta: int = total - _log_sent
	if delta <= 0:
		return messages
	var window: int = state.log_lines.size()
	var fresh: Array = state.log_lines.slice(maxi(0, window - delta))
	_log_sent = total
	for raw_seat in messages.keys():
		var msg = messages[raw_seat]
		if msg is Dictionary:
			(msg as Dictionary)["logs"] = fresh.duplicate()
	return messages


## welcome（首次/重连/补同步）下发的公共战报窗口；同时把增量游标对齐当前累计条数。
func welcome_logs() -> Array:
	if state == null:
		return []
	_log_sent = int(state.log_total)
	return state.log_lines.duplicate()


func _handle_answer(msg: Dictionary, seat: String) -> Dictionary:
	_fx_buf.clear()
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
	var before_hex := _unit_hex_map()
	var answer: Dictionary = Flow.apply_answer(state, combat, decision, choice)
	if bool(answer.get("ok", false)) and str(decision.get("kind", "")) == Flow.K_STEP_LOSS:
		_advance_step_pending()
	if not bool(answer.get("ok", false)):
		_restore(before)
		return _fail(str(answer.get("error", Proto.ERR_ILLEGAL)),
			str(answer.get("detail", "")))
	_mark_actor_moves(before_hex, side, seat, "answer")
	seq += 1
	_ai_stalled = false
	_refresh_decision()
	var persisted := _persist()
	if not bool(persisted.get("ok", false)):
		_restore(before)
		return _fail(Proto.ERR_STORE_FAILED, str(persisted.get("error", "")))
	last_engineer = {}
	var events: Array = state.log_lines.slice(maxi(0, state.log_lines.size() - 3))
	return {"ok": true, "seq": seq,
		"messages": _attach_logs(_committed_for_seats(events))}


# ---------------------------------------------------------------- 命令执行

func _apply_command(kind: String, side: String, payload: Dictionary,
		seat: String = "") -> Dictionary:
	match kind:
		"setup_place":
			return _do_setup_place(side, payload)
		"setup_auto":
			return _do_setup_auto(side)
		"setup_confirm":
			return _do_setup_confirm(side, seat)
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
			return _do_end_phase(side, seat)
		"undo":
			return _do_undo(side)
	return {"ok": false, "error": Proto.ERR_UNKNOWN_KIND}


## 待选未答时允许撤回的棋盘类待选：它们由「结束阶段/移动」直接产生，
## 单机撤回同样会连同待选窗一起退回去；战斗/撤退等待骰后的结算不在此列。
func _undo_pending_decision_ok(side: String) -> bool:
	if decision.is_empty():
		return true
	if str(decision.get("owner", "")) != side:
		return false
	return str(decision.get("kind", "")) in ["overstack", "bridge", "reinforcement"]


## 联机撤回的权威判定：只有当前行动方、且栈顶是自己的一步才准退。
func _undo_check(side: String) -> Dictionary:
	if state == null:
		return {"ok": false, "detail": "没有棋局"}
	if bool(state.game_over):
		return {"ok": false, "detail": "本局已结束"}
	if bool(state.setup_active):
		return {"ok": false, "detail": "初设阶段不能撤回"}
	if not bool(state.undo_enabled):
		return {"ok": false, "detail": "当前不能撤回"}
	if state.undo_stack.is_empty():
		return {"ok": false, "detail": "没有可撤回的步骤"}
	if side == "" or side != str(state.active_side):
		return {"ok": false, "detail": "现在不是你这一席操作"}
	var entry: Dictionary = state.undo_stack[state.undo_stack.size() - 1]
	var owner := str(state.undo_owner())
	if owner != "" and owner != side:
		return {"ok": false, "detail": "只能撤回本方的行动"}
	if not combat.is_empty() or not step_pending.is_empty() or not step_queue.is_empty():
		return {"ok": false, "detail": "战斗尚未结算"}
	if not interrupt.is_empty():
		return {"ok": false, "detail": "对手正在插入空袭"}
	if not pending_barrage.is_empty():
		return {"ok": false, "detail": "先结算已宣布的炮击"}
	if not decision.is_empty() and not _undo_pending_decision_ok(side):
		return {"ok": false, "detail": "还有待选事项未完成"}
	return {"ok": true, "label": str(entry.get("label", "")), "owner": owner}


func _undo_view(side: String) -> Dictionary:
	var info := _undo_check(side)
	if not bool(info.get("ok", false)):
		return {"available": false, "label": ""}
	return {"available": true, "label": str(info.get("label", ""))}


func _do_undo(side: String) -> Dictionary:
	var info := _undo_check(side)
	if not bool(info.get("ok", false)):
		return {"ok": false, "error": Proto.ERR_ILLEGAL,
			"detail": str(info.get("detail", ""))}
	var label := str(info.get("label", ""))
	if not state.undo():
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "没有可撤回的步骤"}
	# 撤回把 AI 可能推进过的半回合也一起退回；清掉半回合标记，下一拍重新开局。
	_ai_turn_mark.clear()
	# 撤回改变了局面：已锁定的队友需要重新确认，避免锁在旧局面上。
	phase_locks.clear()
	_phase_lock_key = _phase_lock_key_now()
	var who: String = state.side_name(side)
	state.log_event("%s 撤回一步%s" % [who, ("：" + label) if label != "" else ""])
	return {"ok": true, "logsReset": true}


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


func _do_setup_confirm(side: String, seat: String = "") -> Dictionary:
	if not state.setup_active or side != str(state.setup_side):
		return {"ok": false, "error": Proto.ERR_WRONG_SEAT}
	# 该席还能发命令就说明已经回到席位，按在线处理。
	if seat != "":
		offline_seats.erase(str(seat))
	_sync_phase_locks()
	var required := _phase_lock_required(side)
	if seat == "" or not required.has(seat):
		seat = str(required[0]) if not required.is_empty() else ""
	if required.size() > 1 and phase_locks.has(seat):
		phase_locks.erase(seat)
		return {"ok": true}
	var fs: Dictionary = state.setup_engineer_ferry()
	if not fs.is_empty() and str(fs.get("side", "")) == str(state.setup_side) \
			and not state.setup_engineer_ferry_placed():
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "先指定初设渡口"}
	if required.size() <= 1:
		var single := _advance_setup_confirm()
		if bool(single.get("ok", false)):
			phase_locks.clear()
			_phase_lock_key = _phase_lock_key_now()
		return single
	phase_locks[seat] = true
	var locked := 0
	for s in required:
		if phase_locks.has(s):
			locked += 1
	if locked < required.size():
		return {"ok": true}
	var advanced := _advance_setup_confirm()
	if not bool(advanced.get("ok", false)):
		phase_locks.erase(seat)
		return advanced
	phase_locks.clear()
	_phase_lock_key = _phase_lock_key_now()
	return advanced


func _advance_setup_confirm() -> Dictionary:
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
	var lead := str(ids[0]) if not ids.is_empty() else ""
	var move_path: Array = state.move_path(lead, target) if lead != "" else []
	for raw in ids:
		if not state.move_unit(str(raw), target):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": str(state.notice)}
	if move_path.size() >= 2:
		# 行进动画事件：主机由 state.fx_event 当场播，客机随 committed.fx 回放。
		state.fx_event.emit("move", {"uid": lead, "path": move_path,
			"group": ids.duplicate(), "step": 0.05})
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
	var parsed: Dictionary = _barrage_parse_units(payload.get("units", []))
	var picks: Array = parsed["picks"]
	var onmap: Array = parsed["onmap"]
	var has_air := int(parsed["air"]) > 0
	if picks.is_empty():
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "没有可结算的炮兵"}
	if has_air and state.air_committed_left(target) <= 0 \
			and not state.air_targets(side).has(target):
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "空袭无法加入此炮击"}
	# 与单机 _resolve_barrage 同口径：1.10 同一格火力先全部点名再结算；
	# 离图炮（INS 2.5）不参与盘上炮兵的宣布名单，由 offmap_fire 自己记账。
	if (not onmap.is_empty() or has_air) and state.profile != null \
			and state.profile.barrage_declaration_required():
		var declared: Dictionary = state.declare_barrage(target, onmap,
			side if has_air else "")
		if declared.is_empty() or not bool(declared.get("ok", false)):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": str(declared.get("reason", ""))}
	if has_air:
		# 1.10：同一格的火力先全部点名再结算第一发，所以按枚数一次登记。
		var air_decl: Dictionary = state.declare_air_strike(side, target,
			int(parsed["air"]), bool(parsed["airBreakdown"]))
		if air_decl.is_empty() or not bool(air_decl.get("ok", false)):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": str(air_decl.get("reason", ""))}
	# 按玩家点选顺序逐发结算（与单机 _barrage_pump 一致）：空袭 / 离图炮 / 盘上炮兵。
	var resolved := 0
	for raw in picks:
		var id := str(raw)
		var is_air := id == "air_strike" or id.begins_with("air_strike#")
		# 目标格已被打空时地面炮兵跳过，已点名的空袭按规则仍要结算完。
		if not is_air and state.enemy_units_at(target, side).is_empty():
			continue
		var r: Dictionary
		if is_air:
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
	if resolved == 0:
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "所选炮兵都无法打到该格"}
	return {"ok": true}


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


## 当前锁定归属哪一方：初设期看 setup_side（此时 active_side 可能仍是另一方）。
func _lock_side_now() -> String:
	if state == null:
		return ""
	if bool(state.setup_active):
		return str(state.setup_side)
	return str(state.active_side)


func _phase_lock_key_now() -> String:
	if state == null:
		return ""
	var setup_tag := "setup:" + str(state.setup_side) if bool(state.setup_active) else "play"
	return "%d|%d|%s|%s" % [int(state.turn), int(state.phase),
		str(state.active_side), setup_tag]


## 掉线席位由房主巡检更新；重新入席时清除标记，恢复该席的锁定要求。
func set_seat_offline(seat: String, offline: bool) -> void:
	var key := str(seat)
	if key == "":
		return
	if offline:
		offline_seats[key] = true
		needs_resync_seats[key] = true
		_last_sent_views.erase(key)
	else:
		offline_seats.erase(key)


## 该席是否处于掉线待重同步：期间不发 committed，重连 welcome 时清除。
func seat_needs_resync(seat: String) -> bool:
	return needs_resync_seats.has(str(seat))


## 当前行动方需要锁定的席位：去掉已过宽限的掉线席；全席掉线时退回全员，避免空集。
func _phase_lock_required(side: String) -> Array:
	var all := side_seats(side)
	var out: Array = []
	for raw in all:
		if not offline_seats.has(str(raw)):
			out.append(str(raw))
	if out.is_empty():
		return all
	return out


## 阶段/回合/行动方变化时旧锁定自动作废，不把上一个阶段的“已锁定”带进新阶段。
func _sync_phase_locks() -> void:
	var key := _phase_lock_key_now()
	if key != _phase_lock_key:
		_phase_lock_key = key
		phase_locks.clear()
	if phase_locks.is_empty() or state == null:
		return
	var side := _lock_side_now()
	if side == "":
		phase_locks.clear()
		return
	var required := _phase_lock_required(side)
	if required.size() <= 1:
		# 只剩一席在线时该席无需锁定；清掉在线席的旧锁，但保留掉线席的锁定，
		# 这样掉线队友重连回原席后仍能恢复“已锁定”进度。
		for raw in required:
			phase_locks.erase(str(raw))


func _seat_phase_locked(seat: String) -> bool:
	_sync_phase_locks()
	return phase_locks.has(str(seat))


## 结束阶段前的规则闸门（增援补充兵/空袭拆分）；通过返回空串。
func _end_phase_block_detail(side: String) -> String:
	var prof = state.profile
	if int(state.phase) == GameState.Phase.REINFORCEMENT \
			and not state.setup_active and not state.dz_active and prof != null:
		if prof.has_method("replacement_need_choice") \
				and bool(prof.replacement_need_choice(state, side)):
			return "本回合还有补充兵没有用（1.11）"
		if prof.has_method("air_breakdown_limit") and state.barrage != null \
				and state.air_remaining(side) > 0 and state.air_split_max(side) > 0 \
				and not bool(state.barrage.air_split_set.get(side, false)):
			return "先用空军按钮决定空袭拆分（1.9b）"
	return ""


func _advance_end_phase(side: String) -> Dictionary:
	var before := [int(state.turn), int(state.phase), str(state.active_side)]
	state.notice = ""
	state.end_phase()
	var moved := int(state.turn) != int(before[0]) \
		or int(state.phase) != int(before[1]) \
		or str(state.active_side) != str(before[2])
	if not moved and str(state.notice) != "":
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": str(state.notice)}
	return {"ok": true}


## 单席本方：点结束立即推进（原行为）；多人同方：首次点击只锁定本席，
## 再点取消锁定，本方全部席位都锁定后才真正推进阶段。
func _do_end_phase(side: String, seat: String = "") -> Dictionary:
	# 该席还能发命令就说明已经回到席位，按在线处理。
	if seat != "":
		offline_seats.erase(str(seat))
	_sync_phase_locks()
	var required := _phase_lock_required(side)
	if required.size() <= 1:
		var blocked_one := _end_phase_block_detail(side)
		if blocked_one != "":
			return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": blocked_one}
		var advanced_one := _advance_end_phase(side)
		if bool(advanced_one.get("ok", false)):
			phase_locks.clear()
			_phase_lock_key = _phase_lock_key_now()
		return advanced_one
	if seat == "" or not required.has(seat):
		seat = str(required[0])
	if phase_locks.has(seat):
		phase_locks.erase(seat)
		return {"ok": true}
	var blocked := _end_phase_block_detail(side)
	if blocked != "":
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": blocked}
	phase_locks[seat] = true
	var locked := 0
	for s in required:
		if phase_locks.has(s):
			locked += 1
	if locked < required.size():
		return {"ok": true}
	var advanced := _advance_end_phase(side)
	if not bool(advanced.get("ok", false)):
		phase_locks.erase(seat)
		return advanced
	phase_locks.clear()
	_phase_lock_key = _phase_lock_key_now()
	return advanced


## 发给双方的公开锁定进度：仅当前行动方/初设方在线席位；单席或只剩一席在线时 need<=1、seats 为空。
## offline 单独报掉线席位数，避免整方掉线时用 teamSize-need 推算误显示 0 人。
func _public_phase_locks() -> Dictionary:
	_sync_phase_locks()
	var side := _lock_side_now()
	var all := side_seats(side) if side != "" else []
	var required := _phase_lock_required(side) if side != "" else []
	var need := required.size()
	var offline_n := 0
	for raw in all:
		if offline_seats.has(str(raw)):
			offline_n += 1
	var locked: Array = []
	if need > 1:
		for raw in phase_locks.keys():
			if bool(phase_locks[raw]) and required.has(str(raw)):
				locked.append(str(raw))
		locked.sort()
	return {"seats": locked, "need": need, "offline": offline_n}


# ---------------------------------------------------------------- 待选刷新

## 炮击/空袭可能在同一笔命令里排队多个减损待选；前面的待选把某枚算子消灭后，
## 后续待选里的旧候选可能已经阵亡。每次刷新先清掉失效候选与已完成项，避免
## AI/玩家选到已消灭单位被 Flow 拒绝而卡住。
func _prune_step_pending() -> void:
	while not step_pending.is_empty():
		var pending: Dictionary = step_pending.get("pending", {})
		var alive: Array = []
		for raw in pending.get("candidates", []):
			var uid := str(raw)
			if state.is_alive(uid) and not alive.has(uid):
				alive.append(uid)
		if bool(pending.get("done", false)) or alive.is_empty():
			_advance_step_pending()
			continue
		if alive.size() != (pending.get("candidates", []) as Array).size():
			var fixed: Dictionary = pending.duplicate(true)
			fixed["candidates"] = alive
			step_pending["pending"] = fixed
		break


func _refresh_decision() -> void:
	var prev := decision
	decision = {}
	_prune_step_pending()
	if not combat.is_empty():
		Flow.settle_combat(state, combat)
		if Flow.combat_done(combat):
			combat = {}
	var d: Dictionary = Flow.board_decision(state, step_pending.get("pending", {}))
	# board_decision 对 step_pending 走 step_loss_decision()，按约定 owner 留空由裁判补；
	# 漏补会让联机 PVE 的 AI 侧减损待选变成无主：_pump_ai_beat 不代答、玩家也看不到选项。
	_bind_step_loss_owner(d)
	# 联机 PVE：AI 方的增援停窗不走待选（人类那份才弹窗），由裁判侧 AI 驱动
	# 用 SimpleAI 的增援步骤直接落位并关窗，避免 AI 方待选无人作答卡死。
	if not d.is_empty() and str(d.get("kind", "")) == Flow.K_REINFORCEMENT \
			and _is_ai_side(str(d.get("owner", ""))):
		d = {}
	if d.is_empty() and not combat.is_empty():
		d = Flow.combat_decision(state, combat)
	if d.is_empty() and not step_pending.is_empty():
		d = Flow.step_loss_decision(step_pending.get("pending", {}))
		_bind_step_loss_owner(d)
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


## 炮击/空袭多候选减损待选的归属：firing = 开火方（75/88 炮），否则归候选单位所属方。
func _bind_step_loss_owner(d: Dictionary) -> void:
	if d.is_empty() or str(d.get("kind", "")) != Flow.K_STEP_LOSS:
		return
	var pending: Dictionary = step_pending.get("pending", {})
	if str(pending.get("chooser", "target")) == "firing":
		var recorded := str(pending.get("side", ""))
		d["owner"] = recorded if recorded != "" else str(state.active_side)
	else:
		d["owner"] = _candidate_side(pending.get("candidates", []))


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
	# 多人同方：归属方所有席位都拿到同一份选项，任意一席先提交先生效。
	var owner := str(decision.get("owner", ""))
	if owner != "" and seat_side(seat) == owner:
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


## 四个玩家四个扑克牌花色：按本局人类席位排序分配 0♠ 1♥ 2♣ 3♦（超过 4 席循环）。
## 2v2 的 a/a2/b/b2 或同方 4 人 a/a2/a3/a4 都能各自拿到不同花色。
func _seat_suit_index(seat: String) -> int:
	if seat == "" or not seats.has(seat):
		return -1
	var keys: Array = seats.keys()
	keys.sort()
	var idx := keys.find(seat)
	return idx % 4 if idx >= 0 else -1


func _unit_hex_map() -> Dictionary:
	var out := {}
	for raw_uid in state.unit_state:
		out[str(raw_uid)] = str((state.unit_state[raw_uid] as Dictionary).get("hex", ""))
	return out


## 某席动了算子（位置发生变化）时，在该算子状态里记下该席花色；
## 初设/阶段收尾/撤回等非移动操作不标记，AI 无人类席位自然不标。
func _mark_actor_moves(before_hex: Dictionary, side: String, seat: String, kind: String) -> void:
	if state == null or kind in ["undo", "setup_place", "setup_auto", "setup_confirm", "end_phase"]:
		return
	var suit := _seat_suit_index(seat)
	if suit < 0:
		return
	for raw_uid in state.unit_state.keys():
		var st: Dictionary = state.unit_state[raw_uid]
		if bool(st.get("eliminated", false)):
			continue
		var hx := str(st.get("hex", ""))
		if hx == "" or hx == str(before_hex.get(str(raw_uid), "")):
			continue
		if str(state.unit_side(str(raw_uid))) != side:
			continue
		st["mover_suit"] = suit


## 记下某席声明支持紧凑视图（HELLO 里带 slimView）。
func mark_slim(seat: String) -> void:
	slim_seats[str(seat)] = true


## 记下某席声明支持增量视图补丁（HELLO 里带 deltaView）。
func mark_delta(seat: String) -> void:
	delta_seats[str(seat)] = true


## 记下某席声明支持批量事务回执（HELLO 里带 batchCommit）。
func mark_batch(seat: String) -> void:
	batch_seats[str(seat)] = true


func _is_delta(seat: String) -> bool:
	return delta_seats.has(str(seat))


## welcome/resync 下发全量视图后记录该席基线，下一笔提交起可只发补丁。
func note_welcome(seat: String, view: Dictionary) -> void:
	var sid := str(seat)
	needs_resync_seats.erase(sid)
	offline_seats.erase(sid)
	if not _is_delta(sid) or view.is_empty():
		_last_sent_views.erase(sid)
		return
	_last_sent_views[sid] = {"seq": seq, "compact": _is_slim(sid),
		"view": view}


## 从旧本席视图到新视图的显式 set/delete 补丁：
## 顶层字段只发送有变化的键（缺键按现有 lean_commit 语义视为沿用本地，不删除）；
## units 只发送新增/变化的单位整条与已消失单位列表。
func _make_view_patch(old_view: Dictionary, new_view: Dictionary) -> Dictionary:
	var fields := {}
	for key in new_view.keys():
		var k := str(key)
		if k == "units":
			continue
		if not old_view.has(key) or old_view[key] != new_view[key]:
			fields[k] = new_view[key]
	var patch_units := {}
	var old_units = old_view.get("units", {})
	var new_units = new_view.get("units", {})
	if not old_units is Dictionary:
		old_units = {}
	if not new_units is Dictionary:
		new_units = {}
	for raw_uid in (new_units as Dictionary).keys():
		var uid := str(raw_uid)
		if not (old_units as Dictionary).has(raw_uid) \
				or (old_units as Dictionary)[raw_uid] != (new_units as Dictionary)[raw_uid]:
			patch_units[uid] = (new_units as Dictionary)[raw_uid]
	var removed: Array = []
	for raw_uid in (old_units as Dictionary).keys():
		if not (new_units as Dictionary).has(raw_uid):
			removed.append(str(raw_uid))
	var patch := {"fields": fields}
	if not patch_units.is_empty():
		patch["units"] = patch_units
	if not removed.is_empty():
		patch["removedUnits"] = removed
	return patch


func _is_slim(seat: String) -> bool:
	return slim_seats.has(str(seat))


## 本席视图：公共局面只构一份（_view_base），各席按需再补本席字段；
## 玩家花色只发给己方席位，对手视图里不出现。
func view_for(seat: String) -> Dictionary:
	return _seat_view(_view_base_with_suits(_view_base(_is_slim(seat)), seat_side(seat)), str(seat))


## 单枚原子的视图条目。compact=true 时只写非默认字段（客机 ViewMirror 按缺省值补齐），
## 常规局面下省掉每个算子 20 余个默认键；紧凑视图只在客席声明后启用。
func _unit_view(uid: String, st: Dictionary, compact: bool) -> Dictionary:
	var def_ctrl := str((state.unit_defs.get(uid, {}) as Dictionary).get("side", ""))
	# unit_side(uid) 就是 controller 覆盖值（缺省为定义方）；顺带省掉两次函数查表。
	var ctrl := str(st.get("controller", def_ctrl))
	var hx := str(st.get("hex", ""))
	if compact:
		var u := {"hex": hx, "side": ctrl}
		if ctrl != def_ctrl:
			u["controller"] = ctrl
		if bool(st.get("face_back", false)):
			u["faceBack"] = true
		if bool(st.get("step_loss", false)):
			u["stepLost"] = true
		if bool(st.get("dg", false)):
			u["dg"] = true
		if bool(st.get("moved", false)):
			u["moved"] = true
		if bool(st.get("attacked", false)):
			u["attacked"] = true
		if bool(st.get("exited", false)):
			u["exited"] = true
		if bool(st.get("oos", false)):
			u["oos"] = true
		if bool(st.get("disordered", false)):
			u["disordered"] = true
		if bool(st.get("defended", false)):
			u["defended"] = true
		if bool(st.get("defend_exempt", false)):
			u["defendExempt"] = true
		if bool(st.get("start_in_ezoc", false)):
			u["startInEzoc"] = true
		var mp_spent := float(st.get("mp_spent", 0.0))
		if mp_spent != 0.0:
			u["mpSpent"] = mp_spent
		var barraged_turn := int(st.get("barraged_turn", -1))
		if barraged_turn != -1:
			u["barragedTurn"] = barraged_turn
		var air_dropped_turn := int(st.get("air_dropped_turn", -1))
		if air_dropped_turn != -1:
			u["airDroppedTurn"] = air_dropped_turn
		var entry_turn := int(st.get("entry_turn", -1))
		if entry_turn != -1:
			u["entryTurn"] = entry_turn
		var reinf_turn := int(st.get("reinf_turn", -1))
		if reinf_turn != -1:
			u["reinfTurn"] = reinf_turn
		var reinf_hex := str(st.get("reinf_hex", ""))
		if reinf_hex != "":
			u["reinfHex"] = reinf_hex
		var no_move_turn := int(st.get("no_move_turn", -1))
		if no_move_turn != -1:
			u["noMoveTurn"] = no_move_turn
		if bool(st.get("road_marched", false)):
			u["roadMarched"] = true
		var air_moves := int(st.get("air_moves", 0))
		if air_moves != 0:
			u["airMoves"] = air_moves
		if bool(st.get("stadium_jumper", false)):
			u["stadiumJumper"] = true
		return u
	return {
		"hex": hx,
		"side": ctrl,
		"controller": ctrl,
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
		"reinfTurn": int(st.get("reinf_turn", -1)),
		"reinfHex": str(st.get("reinf_hex", "")),
		"noMoveTurn": int(st.get("no_move_turn", -1)),
		"roadMarched": bool(st.get("road_marched", false)),
		"airMoves": int(st.get("air_moves", 0)),
		"stadiumJumper": bool(st.get("stadium_jumper", false)),
		"moverSuit": -1,
	}


## 初设块：紧凑视图在非初设期只报开关与初设方，不重复发几百 KB 的初设分组。
func _setup_view(compact: bool) -> Dictionary:
	if compact and not bool(state.setup_active):
		return {"active": false, "side": str(state.setup_side)}
	return {
		"active": bool(state.setup_active),
		"side": str(state.setup_side),
		"groups": state.setup_groups.duplicate(true),
		"selected": int(state.setup_selected),
		"selectedUnit": str(state.setup_selected_unit),
		"selectedUnits": state.setup_selected_units.duplicate(),
		"placed": int(state.setup_placed_units),
		"sideConfirmed": state.setup_side_confirmed.duplicate(true),
		"remaining": int(state.setup_remaining_groups(str(state.setup_side))),
	}


## 与席位无关的公共局面（各席共享只读；本笔提交只构一次）。
## lean_commit=true 仅用于紧凑视图的常规回执：未变化的增援批次不再每笔重复下发，
## welcome/补同步仍走完整块（lean_commit=false）保证新客机拿到全量。
func _view_base(compact: bool, lean_commit: bool = false) -> Dictionary:
	var units := {}
	var unit_state: Dictionary = state.unit_state
	for raw_uid in unit_state:
		var st: Dictionary = unit_state[raw_uid]
		if bool(st.get("eliminated", false)):
			continue
		units[str(raw_uid)] = _unit_view(str(raw_uid), st, compact)
	var vp: Dictionary = {}
	if bool(state.game_over):
		vp = state.compute_vp()
	var base := {
		"matchId": match_id,
		"seq": seq,
		"turn": int(state.turn),
		"phase": int(state.phase),
		"phaseName": str(state.phase_name()),
		"activeSide": str(state.active_side),
		"activeName": str(state.side_name(str(state.active_side))),
		"weather": str(state.weather),
		"gameOver": bool(state.game_over),
		"units": units,
		"control": state.control.duplicate(),
		"setup": _setup_view(compact),
		"combat": _public_combat(),
		"interrupt": interrupt.duplicate(true),
		"pendingBarrage": _public_pending_barrage(),
		# 客机仍用本地 GameState 做面板预判；弹药、炮击计数、增援批次和
		# 空袭余量都是裁判会推进的公开动态层，不能只靠客户端初始局面。
		"ammo": state.ammo.duplicate(true),
		"barrage": state.barrage.snapshot() if state.barrage != null else {},
		# INS 2.5 离图炮台的已射记录：客机的候选/覆盖要跟裁判一致，打完一门不再列出。
		"offmap": state.offmap.snapshot() if state.offmap != null else {},
		"lastEngineer": last_engineer.duplicate(true),
		"vp": vp,
		# 联机 PVE：客机据此走与单机 PVE 同一套界面流程（AI 芯片/难度、AI 行动中、上一行动报告）。
		"aiSides": ai_sides.duplicate(),
		"aiReport": ai_report,
		"aiReportSeq": ai_report_seq,
		"phaseLocks": _public_phase_locks(),
	}
	if compact and lean_commit:
		var due_sig := JSON.stringify(state.due_reinforcements)
		if str(_reinf_due_sent.get(compact, "")) != due_sig:
			_reinf_due_sent[compact] = due_sig
			base["reinfDue"] = state.due_reinforcements.duplicate(true)
	else:
		base["reinfDue"] = state.due_reinforcements.duplicate(true)
	return base


## 花色隐私：只把己方算子的最后行动花色写进本席视图，对手算子保持 -1/省略；
## 只有动过的算子做浅拷贝改写，其余条目与公共底共享，开销很小。
func _view_base_with_suits(base: Dictionary, viewer_side: String) -> Dictionary:
	if viewer_side == "":
		return base
	var units: Dictionary = base.get("units", {})
	var unit_state: Dictionary = state.unit_state
	var own := {}
	for raw_uid in units.keys():
		var uid := str(raw_uid)
		if str(state.unit_side(uid)) != viewer_side:
			continue
		var suit := int((unit_state.get(uid, {}) as Dictionary).get("mover_suit", -1))
		if suit < 0:
			continue
		var u: Dictionary = (units[raw_uid] as Dictionary).duplicate()
		u["moverSuit"] = suit
		own[raw_uid] = u
	if own.is_empty():
		return base
	var out: Dictionary = base.duplicate()
	var units_copy: Dictionary = units.duplicate()
	for raw_uid in own.keys():
		units_copy[raw_uid] = own[raw_uid]
	out["units"] = units_copy
	return out


## 在公共局面上补本席专属字段（浅拷贝：大块公共数据各席共享只读）。
func _seat_view(base: Dictionary, seat: String) -> Dictionary:
	var side := seat_side(seat)
	var v: Dictionary = base.duplicate()
	v["seat"] = seat
	v["side"] = side
	v["decision"] = _public_decision(seat)
	v["reinf"] = _public_reinf(side)
	v["air"] = NetAirdrop.view_for(state, side, last_air)
	v["work"] = _view_work(seat)
	# 联机撤销按本席视图下发：客户端不能拿本地镜像的撤回栈判按钮状态。
	v["undo"] = _undo_view(side)
	v["teamSize"] = side_seats(side).size()
	v["phaseLocked"] = side != "" and _lock_side_now() == side \
		and phase_locks.has(str(seat))
	# 本席自己的花色（等待室/盘面本地画笔着色用）；不泄露给对手。
	v["seatSuit"] = _seat_suit_index(seat)
	return v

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


## 每个席位拿到的是自己的视图，不是对手的；视图与摘要每席只算一次。
## 把本笔权威局面产生的 fx_event 一并下发，客机按 seq 去重后回放动画。
func _committed_for_seats(events: Array, logs_reset: bool = false,
		view_base_seq: int = -1) -> Dictionary:
	var patch_base_seq := view_base_seq if view_base_seq >= 0 else seq - 1
	var fx: Array = _fx_buf.duplicate(true)
	_fx_buf.clear()
	var logs_reset_lines: Array = []
	if logs_reset and state != null:
		logs_reset_lines = state.log_lines.duplicate()
	var messages := {}
	# 同一笔提交的公共局面只构一份（紧凑/完整各至多一份）；轻量指纹只读公共字段，也只算一次。
	var raw_bases := {}
	var bases := {}
	var stamps := {}
	for s in seats:
		var seat := str(s)
		# 掉线待重同步的席位不构视图/不占中继队列；重连 welcome 会发最新全量局面。
		if needs_resync_seats.has(seat):
			continue
		var compact := _is_slim(seat)
		if not raw_bases.has(compact):
			raw_bases[compact] = _view_base(compact, true)
			stamps[compact] = Proto.view_stamp(raw_bases[compact])
		var side := seat_side(seat)
		var bkey := str(compact) + "|" + side
		if not bases.has(bkey):
			bases[bkey] = _view_base_with_suits(raw_bases[compact], side)
		var seat_view: Dictionary = _seat_view(bases[bkey], seat)
		var msg: Dictionary = {}
		var patch_used := false
		if _is_delta(seat) and not logs_reset and _last_sent_views.has(seat):
			var base = _last_sent_views[seat]
			if base is Dictionary and int((base as Dictionary).get("seq", -1)) == patch_base_seq \
					and bool((base as Dictionary).get("compact", false)) == compact \
					and (base as Dictionary).get("view") is Dictionary \
					and not ((base as Dictionary).get("view") as Dictionary).is_empty():
				var patch := _make_view_patch(
					(base as Dictionary).get("view") as Dictionary, seat_view)
				# 变化过大时直接发全量，避免补丁反而比整份视图更大。
				var patch_chars := JSON.stringify(patch).length()
				var full_chars := JSON.stringify(seat_view).length()
				if patch_chars < full_chars:
					msg = Proto.make_committed_patch(match_id, seq, patch, patch_base_seq,
						events, _public_decision(seat), str(stamps[compact]))
					patch_used = true
		if not patch_used:
			msg = Proto.make_committed(match_id, seq,
				seat_view, events, _public_decision(seat), false,
				str(stamps[compact]))
		if _is_delta(seat):
			_last_sent_views[seat] = {"seq": seq, "compact": compact, "view": seat_view}
		if logs_reset:
			msg["logsReset"] = logs_reset_lines.duplicate()
		if not fx.is_empty():
			msg["fx"] = fx.duplicate(true)
		messages[s] = msg
	return messages


func _on_state_fx(kind: String, payload: Dictionary) -> void:
	_fx_buf.append({"kind": kind, "payload": payload.duplicate(true)})


# ---------------------------------------------------------------- 联机 PVE：AI 方驱动

func _is_ai_side(side: String) -> bool:
	return side != "" and ai_sides.has(side)


func has_ai_side() -> bool:
	return not ai_sides.is_empty()


## AI 方不进 seats（不生成邀请/不算掉线），由裁判进程里的 AiCommander 代打。
func _init_ai_drivers() -> void:
	_ai.clear()
	for raw_side in ai_sides.keys():
		var side := str(raw_side)
		var cmd = AiCommanderScript.new()
		cmd.setup(state, side, str(ai_sides[raw_side]))
		cmd.defer_moves = true
		_ai[side] = cmd


func _ai_turn_token() -> String:
	return "%d:%s" % [int(state.turn), str(state.active_side)]


func _ai_commit(before: Dictionary, events: Array, boundary: bool = false) -> Dictionary:
	if _ai_batch_depth > 0:
		# 批处理中：只推进权威状态，整批作为一个逻辑提交在批末统一 seq+1/落盘/投影/广播，
		# 避免日志连续性校验和客机 +1 序号校验因批内跳号失败。
		_refresh_decision()
		for ev in events:
			_ai_batch_events.append(ev)
		_ai_batch_acted = true
		if boundary:
			_ai_batch_boundary = true
		return {"ok": true, "acted": true, "seq": seq, "events": events, "deferred": true}
	seq += 1
	_refresh_decision()
	var persisted := _persist()
	if not bool(persisted.get("ok", false)):
		_restore(before)
		# 落盘失败：停表并上报原因，等下一次人类提交解开；不每拍空转重试。
		_ai_stalled = true
		var why := str(persisted.get("error", ""))
		if why == "":
			why = "对局日志写入失败"
		return {"ok": false, "acted": false, "error": str(persisted.get("error", "")),
			"detail": "落盘失败：%s" % why, "code": Proto.ERR_STORE_FAILED}
	# AI 半回合收尾（行动权交回人类）：记下本手报告，客机顶栏 AI 芯片与 toast 与单机同口径。
	# 只看“行动权从 AI 方转出”这一条边沿：人类回合里 AI 应答防守待选（减损/撤退等）
	# 也走 _ai_commit，但 before 的 active_side 已是人类方，不能把上一手旧报告
	# 重新写成新序号再广播一遍。
	# 必须写在 boundary 检查点之前：收官那一拍的快照里就要带上最新报告与序号，
	# 裁判进程重启续局（resume）才不丢「上一行动」。
	if has_ai_side():
		var before_side := str((before.get("state", {}) as Dictionary).get("active_side", ""))
		if _is_ai_side(before_side) and not _is_ai_side(str(state.active_side)):
			for raw_side in _ai.keys():
				var ai_cmd = _ai[raw_side]
				if ai_cmd == null or not ai_cmd.has_method("report"):
					continue
				var rep := str(ai_cmd.report())
				if rep != "":
					ai_report = rep
					ai_report_seq = seq
					break
	if boundary and store != null:
		store.write_checkpoint(seq, snapshot())
	# 本拍动作已记完账；生成视图时按人类可操作口径给出撤回可用性。
	# 包装层随后会恢复 undo_enabled，AI 下一拍仍不压撤回点。
	var undo_was := bool(state.undo_enabled)
	state.set_undo_enabled(true)
	var ai_msgs: Dictionary = _attach_logs(_committed_for_seats(events))
	state.set_undo_enabled(undo_was)
	return {"ok": true, "acted": true, "seq": seq, "events": events,
		"messages": ai_msgs}


## 推进一步 AI 方动作（一次提交）。acted=false 表示轮到人类、在等人类作答，
## 或 AI 卡住已停表；调用方稍后再试即可。
func pump_ai_beat() -> Dictionary:
	if state == null or ai_sides.is_empty() or bool(state.game_over):
		return {"ok": true, "acted": false}
	# 与单机 PVE 同口径：AI 行动不压撤回点、也不清掉人类已有的撤回栈；
	# 人类交出阶段后若 AI 没掷骰，仍能撤回自己的上一步（连带退回 AI 已走的棋）。
	var undo_was := bool(state.undo_enabled)
	state.set_undo_enabled(false)
	var r: Dictionary = _pump_ai_beat()
	state.set_undo_enabled(undo_was)
	return r


## 时间预算内连续推进 AI 多步，只做一次落盘与一次广播：
## 大剧本单回合上千步时，逐拍 90ms 广播会把房主与客机都拖死；
## 遇到阶段边界、待选、战斗/空袭窗口或轮次变化即收手，下一次调用继续。
func pump_ai_batch(budget_ms: int = 12, max_steps: int = 64) -> Dictionary:
	if state == null or ai_sides.is_empty() or bool(state.game_over):
		return {"ok": true, "acted": false}
	var undo_was := bool(state.undo_enabled)
	state.set_undo_enabled(false)
	var before_batch: Dictionary = snapshot()
	var before_side := str((before_batch.get("state", {}) as Dictionary).get("active_side", ""))
	_ai_batch_depth += 1
	_ai_batch_events = []
	_ai_batch_acted = false
	_ai_batch_boundary = false
	# 批内各拍产生的 fx_event 统一累计，批末随一次 committed 下发给客机；
	# 不能每拍清空 _fx_buf（否则只看得到最后一拍，甚至被最后一拍的非行动结尾清成空）。
	_fx_buf.clear()
	var steps := 0
	var failed := false
	var stop_err := ""
	var start_us := Time.get_ticks_usec()
	while steps < max_steps:
		var fx_mark := _fx_buf.size()
		var r: Dictionary = _pump_ai_beat()
		if not bool(r.get("ok", false)):
			failed = true
			stop_err = str(r.get("detail", ""))
			break
		if not bool(r.get("acted", false)):
			# 没落账的等待拍（例如等人类答 AA/结束阶段）不把半截特效带进批里。
			_fx_buf.resize(fx_mark)
			break
		steps += 1
		if _ai_batch_boundary:
			break
		if Time.get_ticks_usec() - start_us >= budget_ms * 1000:
			break
	_ai_batch_depth -= 1
	if steps == 0 or failed:
		if failed:
			_restore(before_batch)
			_ai_stalled = true
		_fx_buf.clear()
		_ai_batch_events = []
		_ai_batch_acted = false
		_ai_batch_boundary = false
		state.set_undo_enabled(undo_was)
		if failed:
			if stop_err == "":
				stop_err = "AI 行动失败"
			return {"ok": false, "acted": false, "detail": stop_err}
		return {"ok": true, "acted": false}
	# 整批算一个逻辑提交：批末只递增一次 seq，批内决策序号同步到新 seq。
	seq += 1
	_refresh_decision()
	if not decision.is_empty():
		decision["seq"] = seq
	var persisted := _persist()
	if not bool(persisted.get("ok", false)):
		_restore(before_batch)
		_ai_stalled = true
		_fx_buf.clear()
		_ai_batch_events = []
		_ai_batch_acted = false
		_ai_batch_boundary = false
		state.set_undo_enabled(undo_was)
		var why := str(persisted.get("error", ""))
		if why == "":
			why = "对局日志写入失败"
		return {"ok": false, "acted": false, "error": str(persisted.get("error", "")),
			"detail": "落盘失败：%s" % why, "code": Proto.ERR_STORE_FAILED}
	# 批末统一写 ai_report：只在行动权从 AI 方转出的边沿写一次。
	if has_ai_side():
		if _is_ai_side(before_side) and not _is_ai_side(str(state.active_side)):
			for raw_side in _ai.keys():
				var ai_cmd = _ai[raw_side]
				if ai_cmd == null or not ai_cmd.has_method("report"):
					continue
				var rep := str(ai_cmd.report())
				if rep != "":
					ai_report = rep
					ai_report_seq = seq
					break
	if _ai_batch_boundary and store != null:
		store.write_checkpoint(seq, snapshot())
	var events: Array = _ai_batch_events.duplicate()
	var undo_was2 := bool(state.undo_enabled)
	state.set_undo_enabled(true)
	var msgs: Dictionary = _attach_logs(_committed_for_seats(events))
	state.set_undo_enabled(undo_was2)
	state.set_undo_enabled(undo_was)
	_ai_batch_events = []
	_ai_batch_acted = false
	_ai_batch_boundary = false
	return {"ok": true, "acted": true, "seq": seq, "steps": steps,
		"events": events, "messages": msgs}


func _pump_ai_beat() -> Dictionary:
	if _ai_batch_depth == 0:
		_fx_buf.clear()
	# 0) AI 方空降初设 DZ/LZ（INS 2.1b）：先于初设和阶段动作完成，
	#    否则 AI 会在 dz_active 未收口时直接开始走回合。
	if bool(state.dz_active):
		if _is_ai_side(str(state.dz_side)):
			return _ai_dz_beat(str(state.dz_side))
		return {"ok": true, "acted": false}
	# 1) AI 方初设：自动铺开 + 确认（与单机 PVE _maybe_auto_setup_ai 同口径）。
	if bool(state.setup_active) and _is_ai_side(str(state.setup_side)):
		return _ai_setup_beat(str(state.setup_side))
	# 1b) 初设方是人类且还没确认完：停表。INS 5.4–5.7/5.12、5.8 这类剧本初设方与
	#     行动方不是同一方，人类确认初设会走 _finish_setup()→_begin_turn() 重置回合；
	#     这之前 AI 若先动了，等于白拿一回合并再动一次。
	if bool(state.setup_active):
		return {"ok": true, "acted": false}
	# 2) 归属 AI 的待选：战损/撤退/推进/超堆叠/爆桥/减损，一律经 Flow 作答。
	if not decision.is_empty():
		if _is_ai_side(str(decision.get("owner", ""))):
			return _ai_answer_beat()
		return {"ok": true, "acted": false}
	# 2b) 作品层空中规划器（FJ 空中弹幕/空降）的待选：归属 AI 方且当前行动方是人类时，
	# 例如人类结算空中弹幕、AI 作防守方答防空——AI 不占人类席位，没真人能替它点，
	# 不自动作答会让 end_phase_block（“请先完成空中弹幕的防空选择”）把阶段永久堵死。
	if state.profile != null and state.profile.has_method("air_planner"):
		var planner = state.profile.air_planner(state)
		if planner != null and planner.has_method("controls"):
			var air_pending: Dictionary = planner.controls().get("pending", {})
			if not air_pending.is_empty():
				var pend_side := str(air_pending.get("side", ""))
				if pend_side == "":
					# FJ 飘散/地形损失待选不带 side 字段，按规划器归属（轴心）。
					pend_side = "axis" if str(state.profile.work_id) == "fallschirmjaeger" \
						else str(state.active_side)
				if _is_ai_side(pend_side) and pend_side != str(state.active_side):
					return _ai_air_pending_beat(pend_side, planner, air_pending)
				if not _is_ai_side(pend_side):
					return {"ok": true, "acted": false}
	# 3) 人类插入空袭 / 已宣布炮击：行动权不在 AI，等人类走完。
	if not interrupt.is_empty() or not pending_barrage.is_empty():
		return {"ok": true, "acted": false}
	var side := str(state.active_side)
	if not _is_ai_side(side) or _ai_stalled:
		return {"ok": true, "acted": false}
	var cmd = _ai.get(side)
	if cmd == null:
		return {"ok": true, "acted": false}
	var mark := _ai_turn_token()
	if str(_ai_turn_mark.get(side, "")) != mark:
		_ai_turn_mark[side] = mark
		cmd.begin_half_turn()
	var before := snapshot()
	var before_key := [int(state.turn), int(state.phase), str(state.active_side)]
	var r: Dictionary = cmd.step()
	var events: Array = []
	# 3a) 防空/空投等人类作答：AI 停住，不结算也不结束阶段。
	if bool(r.get("waiting", false)):
		return {"ok": true, "acted": false}
	if not cmd.pending_move.is_empty():
		var pm: Dictionary = cmd.pending_move
		cmd.pending_move = {}
		var uid := str(pm.get("uid", ""))
		var to := str(pm.get("to", ""))
		var ai_path: Array = state.move_path(uid, to) if uid != "" else []
		if not state.move_unit(uid, to):
			var why := str(state.notice)
			_restore(before)
			_ai_stalled = true
			return {"ok": false, "acted": false, "detail": why}
		if ai_path.size() >= 2:
			state.fx_event.emit("move", {"uid": uid, "path": ai_path,
				"group": [uid], "step": 0.045})
		events.append("%s 移动到 %s" % [state.unit_name(uid), to])
		return _ai_commit(before, events)
	if not cmd.pending_combat.is_empty():
		var d: Dictionary = cmd.pending_combat
		cmd.pending_combat = {}
		combat = {"d": d, "stage": ST_DEF_LOSS, "plan": {}}
		var what := "突袭" if bool(d.get("overrun", false)) else "战斗"
		events.append("%s：%s %s" % [state.side_name(side), what,
			str(d.get("target", ""))])
		return _ai_commit(before, events)
	if bool(r.get("acted", false)):
		events = state.log_lines.slice(maxi(0, state.log_lines.size() - 3))
		return _ai_commit(before, events)
	# 3b) 本阶段无事可做：增援阶段先做强制收尾（1.9b 空袭拆分默认不拆、1.11 补充兵
	#     自动落地，与单机托管 _staff_auto_settle_reinforcement 同口径），再结束阶段，交还行动权。
	state.notice = ""
	var log_from: int = state.log_lines.size()
	_ai_settle_reinforcement(side)
	state.end_phase()
	var moved := int(state.turn) != int(before_key[0]) \
		or int(state.phase) != int(before_key[1]) \
		or str(state.active_side) != str(before_key[2])
	# 阶段没走但挂出了待选（例：阶段末超堆叠要拥有者选、增援停窗）→ 仍提交这一步，
	# 让待选广播出去；既不换相也没有待选才算真卡住，停表等人处理。
	if not moved and Flow.board_decision(state, {}).is_empty():
		var stuck := str(state.notice)
		if stuck == "":
			stuck = "AI 无法结束当前阶段"
		_restore(before)
		_ai_stalled = true
		return {"ok": false, "acted": false, "detail": stuck}
	events = state.log_lines.slice(log_from)
	if events.is_empty():
		events = state.log_lines.slice(maxi(0, state.log_lines.size() - 2))
	return _ai_commit(before, events, moved)


## 增援阶段的非地面收尾：空袭拆分默认不拆（合法选择），补充兵走 AFB 作品层既有的
## 自动落地路径。None / 非增援阶段 / 尚未开打时为空操作。
func _ai_settle_reinforcement(side: String) -> void:
	if state.profile == null or int(state.phase) != GameState.Phase.REINFORCEMENT:
		return
	if bool(state.setup_active) or bool(state.dz_active):
		return
	var prof = state.profile
	if prof.has_method("air_breakdown_limit") and state.barrage != null \
			and int(state.air_remaining(side)) > 0 and int(state.air_split_max(side)) > 0 \
			and not bool(state.barrage.air_split_set.get(side, false)):
		state.declare_air_split(side, 0)
	if prof.has_method("replacement_need_choice") \
			and bool(prof.replacement_need_choice(state, side)) \
			and prof.has_method("apply_replacements"):
		prof.apply_replacements(state, side)


func _ai_dz_beat(side: String) -> Dictionary:
	var cmd = _ai.get(side)
	if cmd == null or not cmd.has_method("resolve_dz"):
		return {"ok": true, "acted": false}
	var before := snapshot()
	var log_from: int = state.log_lines.size()
	if not bool(cmd.resolve_dz()):
		var why := str(state.notice)
		_restore(before)
		if why == "":
			why = "AI 空降初设 DZ/LZ 放置未完成"
		_ai_stalled = true
		return {"ok": false, "acted": false, "detail": why}
	var events: Array = state.log_lines.slice(log_from)
	if events.is_empty():
		events.append("%s 完成 DZ/LZ 放置" % state.side_name(side))
	return _ai_commit(before, events, true)


func _ai_setup_beat(side: String) -> Dictionary:
	var before := snapshot()
	var events: Array = []
	if int(state.setup_remaining_groups(side)) > 0:
		var n: int = state.setup_auto_side(side)
		events.append("%s 自动初设 %d 个单位" % [state.side_name(side), n])
		if int(state.setup_remaining_groups(side)) > 0:
			_restore(before)
			_ai_stalled = true
			return {"ok": false, "acted": false, "detail": "AI 初设还有未落位的组"}
		return _ai_commit(before, events)
	state.notice = ""
	if not state.setup_confirm_side():
		_restore(before)
		_ai_stalled = true
		return {"ok": false, "acted": false, "detail": "AI 初设确认失败"}
	events.append("%s 完成初设" % state.side_name(side))
	return _ai_commit(before, events, true)


## AI 方应答作品层空中待选（防空/飘散/地形损失等）：一次答一项，提交并广播。
func _ai_air_pending_beat(side: String, planner, pending: Dictionary) -> Dictionary:
	var before := snapshot()
	var log_from: int = state.log_lines.size()
	var acted := false
	if str(pending.get("type", "")) == "aaGuns" and planner.has_method("commit_aa_guns"):
		# 防空选炮：按点数上限挑评级最高的可选炮，避免把高炮漏给下一格不用。
		var options: Array = pending.get("options", [])
		var guns: Dictionary = pending.get("guns", {})
		var cap := int(pending.get("cap", 4))
		var total := int(pending.get("points", 0))
		var order := options.duplicate()
		order.sort_custom(func(a, b):
			return int((guns.get(str(a), {}) as Dictionary).get("rating", 0)) \
				> int((guns.get(str(b), {}) as Dictionary).get("rating", 0)))
		var chosen: Array = []
		for raw_uid in order:
			if total >= cap:
				break
			chosen.append(str(raw_uid))
			total += int((guns.get(str(raw_uid), {}) as Dictionary).get("rating", 0))
		if not chosen.is_empty():
			var res: Dictionary = planner.commit_aa_guns(str(pending.get("hex", "")), chosen)
			acted = bool(res.get("ok", false))
	else:
		var cmd = _ai.get(side)
		if cmd != null and cmd.has_method("answer_air_pending"):
			var r: Dictionary = cmd.answer_air_pending(pending, planner)
			acted = bool(r.get("acted", false))
	if not acted and planner.has_method("confirm_choice"):
		# 兜底：确实算不出选择就按要求放弃/跳过，也不能把阶段卡死。
		var fb: Dictionary = planner.confirm_choice("")
		acted = bool(fb.get("ok", false))
	if not acted:
		_restore(before)
		_ai_stalled = true
		return {"ok": false, "acted": false, "detail": "AI 无法应答空中待选"}
	var events: Array = state.log_lines.slice(log_from)
	if events.is_empty():
		events = state.log_lines.slice(maxi(0, state.log_lines.size() - 2))
	return _ai_commit(before, events)


func _ai_answer_beat() -> Dictionary:
	var before := snapshot()
	var d: Dictionary = decision
	var kind := str(d.get("kind", ""))
	var choice := _ai_choice_for(d)
	if bool(choice.get("_fail", false)):
		_restore(before)
		_ai_stalled = true
		return {"ok": false, "acted": false, "detail": "AI 无法作答待选 %s" % kind}
	choice.erase("_fail")
	var answer: Dictionary = Flow.apply_answer(state, combat, decision, choice)
	if not bool(answer.get("ok", false)):
		_restore(before)
		_ai_stalled = true
		return {"ok": false, "acted": false,
			"detail": "AI 作答被拒（%s）：%s" % [kind,
				str(answer.get("detail", answer.get("error", "")))]}
	if kind == Flow.K_STEP_LOSS:
		_advance_step_pending()
	var events: Array = state.log_lines.slice(maxi(0, state.log_lines.size() - 3))
	return _ai_commit(before, events)


func _ai_choice_for(d: Dictionary) -> Dictionary:
	var kind := str(d.get("kind", ""))
	var options: Dictionary = d.get("options", {})
	var side := str(d.get("owner", ""))
	var cmd = _ai.get(side)
	match kind:
		Flow.K_COMBAT_LOSS:
			return _ai_combat_loss_choice(d, options)
		Flow.K_RETREAT_HOP:
			return _ai_retreat_hop_choice(options, side)
		Flow.K_RETREAT_LOSS:
			return _ai_retreat_loss_choice(options, cmd)
		Flow.K_ADVANCE:
			return _ai_advance_choice(options, cmd)
		Flow.K_OVERSTACK:
			return _ai_overstack_choice(options)
		Flow.K_BRIDGE:
			return {"blow": true}
		Flow.K_STEP_LOSS:
			return _ai_step_loss_choice(options, cmd)
	return {"_fail": true}


## 与单机非人类侧一致：不把撤退改判成损失（steps=retreat），战损按 core 默认
## 次序（首点印刷战力最高、之后让未损单位各吃一点）挑合法候选。
## 8.0c：战损点数超出承受容量时按容量封顶；与 Flow 裁判口径一致，避免 AI
## 在 D3r2 这类超容结果上反复选不出合法单位而停表。
func _ai_combat_loss_choice(d: Dictionary, options: Dictionary) -> Dictionary:
	var stage := str(d.get("stage", "def"))
	var rolled: Dictionary = combat.get("d", {})
	var ids: Array = rolled.get("defender_ids" if stage == "def" else "attacker_ids", [])
	var kind := "defense" if stage == "def" else "attack"
	var capacity := int(options.get("capacity", 0))
	if not options.has("capacity"):
		for raw_unit in options.get("units", []):
			if raw_unit is Dictionary:
				capacity += int((raw_unit as Dictionary).get("capacity", 0))
	var need := mini(int(options.get("loss", 0)), maxi(0, capacity))
	var assigned := {}
	var units: Array = []
	for _i in need:
		var legal: Array = state.loss_candidates(ids, kind, assigned)
		if legal.is_empty():
			return {"_fail": true}
		var uid := str(legal[0])
		assigned[uid] = int(assigned.get(uid, 0)) + 1
		units.append(uid)
	return {"steps": int(options.get("retreat", 0)), "units": units}


func _ai_retreat_hop_choice(options: Dictionary, side: String) -> Dictionary:
	var max_hops := maxi(0, int(options.get("steps", 1)) - int(options.get("step", 0)))
	var paths := {}
	for raw in options.get("units", []):
		var unit: Dictionary = raw
		var uid := str(unit.get("uid", ""))
		var origin := str(unit.get("origin", ""))
		var cur := str(unit.get("from", ""))
		var route: Array = []
		for _i in max_hops:
			var opts: Array = state.retreat_next_hexes(uid, origin, cur)
			if opts.is_empty():
				break
			var hop := str(opts[0])
			for raw_hx in opts:
				if not state.is_enemy_zoc(str(raw_hx), side):
					hop = str(raw_hx)
					break
			route.append(hop)
			cur = hop
		paths[uid] = route
	return {"paths": paths}


func _ai_retreat_loss_choice(options: Dictionary, cmd) -> Dictionary:
	var remaining := {}
	for raw in options.get("units", []):
		var u: Dictionary = raw
		remaining[str(u.get("uid", ""))] = int(u.get("capacity", 0))
	var order: Array = []
	for _i in int(options.get("count", 0)):
		var cands: Array = []
		for uid in remaining.keys():
			if int(remaining[uid]) > 0 and state.is_alive(str(uid)):
				cands.append(str(uid))
		if cands.is_empty():
			return {"_fail": true}
		var pick := ""
		if cmd != null:
			pick = str(cmd.choose_step_loss(cands))
		if not cands.has(pick):
			pick = str(cands[0])
		remaining[pick] = int(remaining[pick]) - 1
		order.append(pick)
	return {"order": order}


func _ai_advance_choice(options: Dictionary, cmd) -> Dictionary:
	var allowed: Array = []
	for raw in options.get("units", []):
		var u: Dictionary = raw
		allowed.append(str(u.get("uid", "")))
	var picked: Array = []
	if cmd != null:
		for raw in cmd.choose_advance_units(str(options.get("target", "")), allowed):
			var uid := str(raw)
			if allowed.has(uid) and not picked.has(uid):
				picked.append(uid)
	return {"units": picked, "paths": {}}


func _ai_overstack_choice(options: Dictionary) -> Dictionary:
	var ids: Array = []
	for raw in options.get("units", []):
		var u: Dictionary = raw
		ids.append(str(u.get("uid", "")))
	ids.sort_custom(func(a, b):
		return state.printed_attack(str(a)) < state.printed_attack(str(b)))
	var picks: Array = []
	for i in int(options.get("excess", 0)):
		if i >= ids.size():
			break
		picks.append(str(ids[i]))
	return {"units": picks}


func _ai_step_loss_choice(options: Dictionary, cmd) -> Dictionary:
	var cands: Array = []
	for raw in options.get("units", []):
		var u: Dictionary = raw
		var uid := str(u.get("uid", ""))
		if uid != "" and state.is_alive(uid):
			cands.append(uid)
	var pick := ""
	if cmd != null and not cands.is_empty():
		pick = str(cmd.choose_step_loss(cands))
	if not cands.has(pick):
		pick = str(cands[0]) if not cands.is_empty() else ""
	return {"unit": pick}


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
		"aiSides": ai_sides.duplicate(),
		"aiReport": ai_report,
		"aiReportSeq": ai_report_seq,
		"seq": seq,
		"decisionCounter": decision_counter,
		"combat": combat.duplicate(true),
		"stepPending": step_pending.duplicate(true),
		"stepQueue": step_queue.duplicate(true),
		"decision": decision.duplicate(true),
		"interrupt": interrupt.duplicate(true),
		"pendingBarrage": pending_barrage.duplicate(true),
		"receipts": receipts.duplicate(true),
		"phaseLocks": phase_locks.duplicate(),
		"phaseLockKey": _phase_lock_key,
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
	phase_locks = (snap.get("phaseLocks", {}) as Dictionary).duplicate()
	_phase_lock_key = str(snap.get("phaseLockKey", ""))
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
	var rr: Dictionary = restore_from_snapshot(snap, store_ref, match_id_text)
	if not bool(rr.get("ok", false)):
		return rr
	rr["seq"] = int(loaded.get("seq", rr.get("seq", 0)))
	rr["truncated"] = int(loaded.get("truncated", 0))
	return rr


## 从快照字典重建一局（本地存档 / 网页中继房主检查点共用）：
## 按快照里的作品/剧本/种子重新装配，覆盖动态状态并刷新待选。
static func restore_from_snapshot(snap: Dictionary, store_ref = null,
		match_id_text: String = "") -> Dictionary:
	if not snap is Dictionary or snap.is_empty():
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
	session.match_id = match_id_text if match_id_text != "" else str(snap.get("matchId", ""))
	session.store = store_ref
	session.state = game
	session._last_sent_views.clear()
	session._restore(snap)
	if not session.state.fx_event.is_connected(session._on_state_fx):
		session.state.fx_event.connect(session._on_state_fx)
	session._fx_buf.clear()
	# 进程崩溃/重启后插入方已不在原会话里，不能把行动方永久锁在旧插入态。
	session.interrupt = {}
	session.seats = (snap.get("seats", {}) as Dictionary).duplicate()
	session.ai_sides = (snap.get("aiSides", {}) as Dictionary).duplicate()
	session.ai_report = str(snap.get("aiReport", ""))
	session.ai_report_seq = int(snap.get("aiReportSeq", -1))
	session._init_ai_drivers()
	session.work_id = str(snap.get("workId", ""))
	session.scenario_id = str(snap.get("scenarioId", ""))
	session.content = (snap.get("content", {}) as Dictionary).duplicate(true)
	if session.content.is_empty():
		session.content = Manifest.build(session.work_id, session.scenario_id)
	session._refresh_decision()
	session._log_sent = int(session.state.log_total)
	return {"ok": true, "session": session, "seq": int(snap.get("seq", 0))}
