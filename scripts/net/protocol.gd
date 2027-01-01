class_name NetProtocol
extends RefCounted

## SCS 联机协议（版本 1）。只做信封、白名单与校验，不碰规则。
##
## 设计口径按《SCS联机方案-P2P直连与服务器大厅》第 6 节：
##   - 客户端只提交“意图”，不能自报身份、骰点、战果或 VP；
##   - 每条命令带 commandId + expectedSeq，裁判按 `matchId + seat + commandId`
##     查回执，重发返回原结果，同 ID 换内容直接拒绝；
##   - 待选事项带 decisionId，只接受指定一席、指定选项、指定版本的答复。
##
## 这个文件不依赖 GameState / 场景树，进程内测试与 WSS 传输共用同一套消息。

const VERSION := 1
const MAX_ID := 64
const MAX_TEXT := 400
const MAX_LIST := 64

const T_HELLO := "hello"
const T_WELCOME := "welcome"
const T_COMMAND := "command"
## 玩家批量事务：批内逐条规则执行，批边界统一落盘/投影/广播（连续序号区间）。
const T_COMMAND_BATCH := "command_batch"
const T_COMMITTED := "committed"
const T_REJECTED := "rejected"
const T_RESYNC := "resync"
const T_DECISION := "decision_required"
const T_ANSWER := "answer"
const T_FINISHED := "finished"
const T_PING := "ping"
const T_PONG := "pong"
## 联机协作覆盖层（光标/画笔/标记/擦除）：无序号、不推进局面、不落存档。
const T_OVERLAY := "overlay"

const TYPES := ["hello", "welcome", "command", "command_batch", "committed", "rejected", "resync",
	"decision_required", "answer", "finished", "ping", "pong", "overlay"]

## 客户端可提交的动作；`answer` 单独走答复通道。
const COMMAND_KINDS := ["setup_place", "setup_auto", "setup_confirm", "move", "finish_move",
	"combat", "overrun", "barrage", "barrage_begin", "barrage_resolve", "air_strike", "air_split", "air_interrupt_begin",
	"air_interrupt_end", "end_phase", "undo", "air_drop", "air_adjust",
	"air_dz_choose", "air_dz_place", "air_dz_unplace", "air_dz_historical", "air_dz_confirm",
	"air_plan", "air_plan_cancel", "air_plan_historical", "air_plan_resolve", "air_choice",
	"repl_draw", "repl_place", "repl_return", "repl_flip", "repl_undo_flip",
	"rule_action", "engineer"]
const RULE_ACTION_OPS := ["guard", "gold", "evacuate", "removeStanding", "reorganize",
	"adHoc", "adHocSplit", "truckIn", "truckOut", "placeStanding", "buildGarrison"]
const ENGINEER_KINDS := ["canal_bridge", "ferry", "setup_ferry", "ferry_down", "bridge"]
const ANSWER_KINDS := ["combat_loss", "retreat_hop", "retreat_loss", "advance",
	"overstack", "bridge", "reinforcement", "step_loss", "setup"]

## 错误码：客户端据此翻成可操作的中文 (见 error_text)。
const ERR_BAD_ENVELOPE := "BAD_ENVELOPE"
const ERR_BAD_VERSION := "BAD_VERSION"
const ERR_UNKNOWN_TYPE := "UNKNOWN_TYPE"
const ERR_UNKNOWN_KIND := "UNKNOWN_KIND"
const ERR_BAD_PAYLOAD := "BAD_PAYLOAD"
const ERR_WRONG_SEAT := "WRONG_SEAT"
const ERR_STALE_SEQ := "STALE_SEQ"
const ERR_FUTURE_SEQ := "FUTURE_SEQ"
const ERR_DUP_CONFLICT := "DUP_CONFLICT"
const ERR_NOT_DECIDER := "NOT_DECIDER"
const ERR_BAD_DECISION := "BAD_DECISION"
const ERR_ILLEGAL := "ILLEGAL"
const ERR_PACK_MISMATCH := "PACK_MISMATCH"
const ERR_MATCH_OVER := "MATCH_OVER"
const ERR_NOT_JOINED := "NOT_JOINED"
const ERR_STORE_FAILED := "STORE_FAILED"
const ERR_PAUSED := "PAUSED"
const ERR_UNSUPPORTED := "UNSUPPORTED"
const ERR_LOCKED := "LOCKED"

const _PAYLOAD_KEYS := {
	"setup_place": ["units", "hex"],
	"setup_auto": [],
	"setup_confirm": [],
	"move": ["unitIds", "target"],
	"finish_move": ["unitIds"],
	"combat": ["target", "attackers"],
	"overrun": ["uid", "target"],
	"barrage": ["target", "units"],
	"barrage_begin": ["target", "units"],
	"barrage_resolve": [],
	"air_strike": ["target", "count", "breakdown"],
	"air_split": ["count"],
	"air_interrupt_begin": [],
	"air_interrupt_end": [],
	"end_phase": [],
	"undo": [],
	"air_drop": ["uid"],
	"air_adjust": ["hex"],
	"air_dz_choose": ["choice"],
	"air_dz_place": ["marker", "hex"],
	"air_dz_unplace": ["marker"],
	"air_dz_historical": [],
	"air_dz_confirm": [],
	"air_plan": ["uid", "hex", "choice"],
	"air_plan_cancel": ["uid"],
	"air_plan_historical": [],
	"air_plan_resolve": [],
	"air_choice": ["choice", "choices"],
	"repl_draw": [],
	"repl_place": ["uid", "hex"],
	"repl_return": ["uid"],
	"repl_flip": ["uid"],
	"repl_undo_flip": ["uid"],
	"rule_action": ["uid", "op", "item", "upgrade"],
	"engineer": ["uid", "kind", "hex"],
}


static func error_text(code: String) -> String:
	match code:
		ERR_BAD_ENVELOPE: return "消息格式不对"
		ERR_BAD_VERSION: return "双方协议版本不同"
		ERR_UNKNOWN_TYPE: return "未知消息类型"
		ERR_UNKNOWN_KIND: return "未知动作"
		ERR_BAD_PAYLOAD: return "动作内容不合法"
		ERR_WRONG_SEAT: return "现在不是你这一席操作"
		ERR_STALE_SEQ: return "局面序号已过期，需要补同步"
		ERR_FUTURE_SEQ: return "局面序号超前，请等待裁判下发"
		ERR_DUP_CONFLICT: return "同一命令编号带了不同内容"
		ERR_NOT_DECIDER: return "这一项不由你选择"
		ERR_BAD_DECISION: return "选项不合法或已过期"
		ERR_ILLEGAL: return "规则不接受这一步"
		ERR_PACK_MISMATCH: return "地图或作品版本与房间不同"
		ERR_MATCH_OVER: return "本局已结束"
		ERR_NOT_JOINED: return "尚未入席或席位凭证失效"
		ERR_STORE_FAILED: return "对局保存失败，已退回上一次成功局面"
		ERR_PAUSED: return "对手掉线，对局已暂停；等双方回到席位后继续"
		ERR_UNSUPPORTED: return "本剧本的这项规则尚未接入联机"
		ERR_LOCKED: return "你已锁定本阶段；再点一次「结束阶段」或「确认初设」可取消锁定"
	return "联机错误：%s" % code


static func build(type: String, fields: Dictionary = {}) -> Dictionary:
	var out := fields.duplicate(true)
	out["protocol"] = VERSION
	out["type"] = type
	return out


static func validate(msg) -> Dictionary:
	if not msg is Dictionary:
		return {"ok": false, "error": ERR_BAD_ENVELOPE}
	var d: Dictionary = msg
	if int(d.get("protocol", -1)) != VERSION:
		return {"ok": false, "error": ERR_BAD_VERSION}
	var type := str(d.get("type", ""))
	if type == "":
		return {"ok": false, "error": ERR_BAD_ENVELOPE}
	if not TYPES.has(type):
		return {"ok": false, "error": ERR_UNKNOWN_TYPE}
	return {"ok": true, "type": type}


static func make_command(seat: String, command_id: String, expected_seq: int,
		kind: String, payload: Dictionary) -> Dictionary:
	return build(T_COMMAND, {
		"seat": seat,
		"commandId": command_id,
		"expectedSeq": expected_seq,
		"kind": kind,
		"payload": payload,
	})


static func make_command_batch(seat: String, expected_seq: int, commands: Array) -> Dictionary:
	return build(T_COMMAND_BATCH, {
		"seat": seat,
		"expectedSeq": expected_seq,
		"commands": commands.duplicate(true),
	})


static func make_batch_item(command_id: String, kind: String, payload: Dictionary) -> Dictionary:
	return {"commandId": command_id, "kind": kind, "payload": payload}


static func make_answer(seat: String, decision_id: String, expected_seq: int,
		kind: String, choice: Dictionary) -> Dictionary:
	return build(T_ANSWER, {
		"seat": seat,
		"decisionId": decision_id,
		"expectedSeq": expected_seq,
		"kind": kind,
		"choice": choice,
	})


const _STAMP_MASK := 0x7fffffff


## 轻量视图指纹：只扫一遍单位表并混入关键字段，不做整份视图的规范化/排序/SHA-256。
## 用于常规联机回执兜底：主机与客机视图若漏单位、错格或关键状态不一致能触发重同步，
## 同时避免 100–200KB 视图每笔命令都做完整摘要。
static func view_stamp(view: Dictionary) -> String:
	if not view is Dictionary:
		return ""
	var units = view.get("units", {})
	if not units is Dictionary:
		units = {}
	var acc_sum := 0
	var acc_xor := 0
	var count := 0
	for raw_uid in units:
		var u = units[raw_uid]
		if not u is Dictionary:
			continue
		var ud: Dictionary = u
		var entry: int = str(raw_uid).hash() & _STAMP_MASK
		entry = ((entry * 131) ^ (str(ud.get("hex", "")).hash() & _STAMP_MASK)) & _STAMP_MASK
		var bits := 0
		if bool(ud.get("stepLost", false)):
			bits |= 1
		if bool(ud.get("dg", false)):
			bits |= 2
		if bool(ud.get("moved", false)):
			bits |= 4
		if bool(ud.get("attacked", false)):
			bits |= 8
		if bool(ud.get("defended", false)):
			bits |= 16
		if bool(ud.get("exited", false)):
			bits |= 32
		if bool(ud.get("oos", false)):
			bits |= 64
		if bool(ud.get("faceBack", false)):
			bits |= 128
		if bool(ud.get("disordered", false)):
			bits |= 256
		entry = ((entry * 131) ^ bits) & _STAMP_MASK
		entry = ((entry * 131) ^ int(round(float(ud.get("mpSpent", 0.0)) * 10.0))) & _STAMP_MASK
		entry = ((entry * 131) ^ (str(ud.get("controller", "")).hash() & _STAMP_MASK)) & _STAMP_MASK
		entry = ((entry * 131) ^ (str(ud.get("side", "")).hash() & _STAMP_MASK)) & _STAMP_MASK
		acc_sum = (acc_sum + entry) & _STAMP_MASK
		acc_xor = (acc_xor ^ entry) & _STAMP_MASK
		count += 1
	var side_h: int = str(view.get("activeSide", "")).hash() & _STAMP_MASK
	var weather_h: int = str(view.get("weather", "")).hash() & _STAMP_MASK
	var control = view.get("control", {})
	var control_n: int = (control as Dictionary).size() if control is Dictionary else 0
	return "%d:%d:%d:%d:%d:%d:%d:%d:%d" % [
		int(view.get("turn", 0)), int(view.get("phase", 0)), side_h, weather_h,
		1 if bool(view.get("gameOver", false)) else 0,
		count, acc_sum, acc_xor, control_n]


static func make_committed(match_id: String, seq: int, view: Dictionary,
		events: Array, decision = null, include_digest: bool = true,
		pre_stamp: String = "") -> Dictionary:
	var payload := {
		"matchId": match_id,
		"seq": seq,
		"view": view,
		"events": events,
	}
	# 整份视图的规范化+摘要对 200KB 级局面是每笔命令的大头；常规联机回执不带
	# viewDigest，改带轻量 viewStamp 兜底，客户端仍按完整摘要或轻量指纹做重同步。
	# 同一笔提交各席公用局面一致：调用方算好一次指纹后经 pre_stamp 传入，不再每席重扫。
	if include_digest:
		payload["viewDigest"] = digest(view)
	elif pre_stamp != "":
		payload["viewStamp"] = pre_stamp
	else:
		payload["viewStamp"] = view_stamp(view)
	var msg := build(T_COMMITTED, payload)
	if decision is Dictionary and not decision.is_empty():
		msg["decision"] = decision
	return msg


## 增量本席视图回执：viewPatch 为从 baseSeq 对应本席视图到当前视图的补丁；
## viewStamp 仍按补丁后的完整视图计算，客机应用后校验不符即重同步。
static func make_committed_patch(match_id: String, seq: int, patch: Dictionary,
		base_seq: int, events: Array, decision = null, pre_stamp: String = "") -> Dictionary:
	var payload := {
		"matchId": match_id,
		"seq": seq,
		"baseSeq": base_seq,
		"viewPatch": patch,
		"events": events,
	}
	if pre_stamp != "":
		payload["viewStamp"] = pre_stamp
	var msg := build(T_COMMITTED, payload)
	if decision is Dictionary and not decision.is_empty():
		msg["decision"] = decision
	return msg


static func make_rejected(match_id: String, seq: int, code: String,
		detail: String = "") -> Dictionary:
	return build(T_REJECTED, {
		"matchId": match_id,
		"seq": seq,
		"code": code,
		"detail": detail,
		"text": error_text(code),
	})


static func make_decision(match_id: String, seq: int, decision: Dictionary) -> Dictionary:
	return build(T_DECISION, {
		"matchId": match_id,
		"seq": seq,
		"decision": decision,
	})


static func make_resync(match_id: String, seq: int, reason: String = "") -> Dictionary:
	return build(T_RESYNC, {
		"matchId": match_id,
		"seq": seq,
		"reason": reason,
	})


## 命令载荷只认白名单键；值按类型与长度检查，拒绝脚本路径/任意方法这类东西。
static func validate_payload(kind: String, payload) -> Dictionary:
	if not _PAYLOAD_KEYS.has(kind):
		return {"ok": false, "error": ERR_UNKNOWN_KIND}
	if not payload is Dictionary:
		return {"ok": false, "error": ERR_BAD_PAYLOAD}
	var allowed: Array = _PAYLOAD_KEYS[kind]
	for key in (payload as Dictionary).keys():
		if not allowed.has(str(key)):
			return {"ok": false, "error": ERR_BAD_PAYLOAD}
	match kind:
		"setup_place":
			if not _is_hex(str(payload.get("hex", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if not _is_id_list(payload.get("units", [])):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"setup_auto", "setup_confirm", "end_phase", "undo", "air_interrupt_begin", "air_interrupt_end", "barrage_resolve":
			pass
		"move":
			if not _is_hex(str(payload.get("target", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if not _is_id_list(payload.get("unitIds", []), 1):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"finish_move":
			if not _is_id_list(payload.get("unitIds", []), 1):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"combat":
			if not _is_hex(str(payload.get("target", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if not _is_id_list(payload.get("attackers", []), 1):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"overrun":
			if not _is_id_list([payload.get("uid", "")], 1):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if not _is_hex(str(payload.get("target", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"barrage", "barrage_begin":
			if not _is_hex(str(payload.get("target", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if not _is_barrage_pick_list(payload.get("units", []), 1):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"air_strike":
			if not _is_hex(str(payload.get("target", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			var count = payload.get("count", 1)
			if not (count is int or count is float):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if int(count) < 0 or int(count) > 12:
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if payload.has("breakdown") and not (payload.get("breakdown") is bool):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"air_split":
			var split = payload.get("count", 0)
			if not (split is int or split is float):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if int(split) < 0 or int(split) > 12:
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"air_drop":
			if not _is_id_list([payload.get("uid", "")], 1):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"air_adjust":
			if not _is_hex(str(payload.get("hex", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"air_dz_choose":
			var dz_choice := str(payload.get("choice", ""))
			if dz_choice != "free" and dz_choice != "historical":
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"air_dz_place":
			if not _is_id_list([payload.get("marker", "")], 1):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if not _is_hex(str(payload.get("hex", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"air_dz_historical":
			pass
		"air_dz_confirm":
			pass
		"air_plan":
			# FJ 空中支援的飞机编号带空格（如 “Ju-87b 1”），按飞行器键校验。
			if not _is_air_key(str(payload.get("uid", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if not _is_hex(str(payload.get("hex", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			var mode := str(payload.get("choice", ""))
			if mode.length() < 1 or mode.length() > 32 or not _is_air_key(mode):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"air_plan_cancel":
			if not _is_air_key(str(payload.get("uid", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"air_choice":
			if str(payload.get("choice", "")).length() > 32:
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if payload.has("choices") and not _is_id_list(payload.get("choices", []), 1):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"repl_draw":
			pass
		"repl_place":
			if not _is_id_list([payload.get("uid", "")], 1):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if not _is_hex(str(payload.get("hex", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"repl_return", "repl_flip", "repl_undo_flip":
			if not _is_id_list([payload.get("uid", "")], 1):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"rule_action":
			if not _is_id_list([payload.get("uid", "")], 1):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			var op := str(payload.get("op", ""))
			if not RULE_ACTION_OPS.has(op):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if op in ["guard", "truckIn", "truckOut", "reorganize", "adHoc", "adHocSplit"]:
				if not _is_id_list([payload.get("item", "")], 1):
					return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if op == "placeStanding" and not _is_hex(str(payload.get("item", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if payload.has("upgrade") and not _is_id_list([payload.get("upgrade", "")], 1):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
		"engineer":
			if not _is_id_list([payload.get("uid", "")], 1):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if not ENGINEER_KINDS.has(str(payload.get("kind", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
			if not _is_hex(str(payload.get("hex", ""))):
				return {"ok": false, "error": ERR_BAD_PAYLOAD}
	return {"ok": true}


# 地图分幅格号可能带下划线（INS 的 E_Top.59.30），格号校验必须放行。
const HEX_CHARS := "0123456789._-ABCDEFGHIJKLMNOPQRSTUVWXYZ"
const ID_CHARS := "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_-"


static func _is_hex(s: String) -> bool:
	if s.length() < 3 or s.length() > 16:
		return false
	for ch in s.to_upper():
		if HEX_CHARS.find(ch) < 0:
			return false
	return true


static func _is_air_key(s: String) -> bool:
	if s.length() < 1 or s.length() > MAX_ID:
		return false
	for ch in s:
		if ID_CHARS.find(ch) < 0 and ch != " ":
			return false
	return true


static func _is_id_item(text: String) -> bool:
	if text.length() > MAX_ID or text.length() < 1:
		return false
	# 只认算子/编队 id 的字符表：拒绝路径、分隔符和脚本片段。
	for ch in text:
		if ID_CHARS.find(ch) < 0:
			return false
	return true


static func _is_id_list(v, min_size: int = 0) -> bool:
	if not v is Array:
		return false
	if (v as Array).size() < min_size or (v as Array).size() > MAX_LIST:
		return false
	for item in v:
		if not item is String:
			return false
		if not _is_id_item(str(item)):
			return false
	return true


## 炮击窗选项目：炮兵/离图炮 id，外加 INS 1.11 空袭的伪项。
## 客户端把空袭按「一枚标记一项」列成 `air_strike#r1`、`air_strike#b1`（拆分子），
## 旧客户端只发一个 `air_strike`；带 `#` 的伪项不是算子 id，不能按算子字符表卡掉。
static func _is_barrage_pick(text: String) -> bool:
	if text == "air_strike":
		return true
	if not text.begins_with("air_strike#"):
		return false
	var rest := text.substr("air_strike#".length())
	if rest.length() < 2 or rest.length() > 3:
		return false
	var tag := rest.substr(0, 1)
	if tag != "r" and tag != "b":
		return false
	var num := rest.substr(1)
	if not num.is_valid_int():
		return false
	var n := int(num)
	return n >= 1 and n <= 12


static func _is_barrage_pick_list(v, min_size: int = 0) -> bool:
	if not v is Array:
		return false
	if (v as Array).size() < min_size or (v as Array).size() > MAX_LIST:
		return false
	for item in v:
		if not item is String:
			return false
		var text := str(item)
		if not _is_barrage_pick(text) and not _is_id_item(text):
			return false
	return true


## 稳定摘要：键序固定、数值口径固定，用于客户端核对本席局面。
static func digest(value) -> String:
	return sha(canonical(value))


static func sha(text: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(text.to_utf8_buffer())
	return ctx.finish().hex_encode()


## JSON 数字不保类型：写出去的 1 读回来是 1.0。规范化时把整值浮点收回整数，
## 让“写盘前算的摘要”和“读回后算的摘要”对得上；非 JSON 类型统一转字符串。
static func canonical(value) -> String:
	return JSON.stringify(_norm(value), "", true, true)


static func _norm(value):
	if value is Dictionary:
		var out := {}
		for k in (value as Dictionary).keys():
			out[str(k)] = _norm((value as Dictionary)[k])
		return out
	if value is Array:
		var arr: Array = []
		for item in value:
			arr.append(_norm(item))
		return arr
	if value is float:
		if is_finite(value) and absf(value - roundf(value)) < 0.000001:
			return int(roundf(value))
		return value
	if value is int or value is bool or value is String or value == null:
		return value
	return str(value)


static func new_command_id() -> String:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var hex := ""
	for i in 8:
		hex += "%08x" % rng.randi()
	return "%s-%s-%s-%s-%s" % [hex.substr(0, 8), hex.substr(8, 4),
		"4" + hex.substr(12, 3), "a" + hex.substr(16, 3), hex.substr(20, 12)]


## 覆盖层笔画坐标打包：归一化坐标 [0,1] 量化为 16 位整数，两个坐标 4 字节，
## base64 后单笔画体积约为 JSON 数组的 1/20，避免长笔画快照把 welcome 撑过中继单条上限。
static func pack_overlay_points(points: Array) -> String:
	var pairs := points.size() / 2
	var bytes := PackedByteArray()
	bytes.resize(pairs * 4)
	var k := 0
	var i := 0
	while i + 1 < points.size():
		var qx := clampi(int(round(clampf(float(points[i]), 0.0, 1.0) * 65535.0)), 0, 65535)
		var qy := clampi(int(round(clampf(float(points[i + 1]), 0.0, 1.0) * 65535.0)), 0, 65535)
		bytes[k] = (qx >> 8) & 255
		bytes[k + 1] = qx & 255
		bytes[k + 2] = (qy >> 8) & 255
		bytes[k + 3] = qy & 255
		k += 4
		i += 2
	return Marshalls.raw_to_base64(bytes)


static func unpack_overlay_points(text: String) -> Array:
	var out: Array = []
	if text == "":
		return out
	var bytes := Marshalls.base64_to_raw(text)
	var k := 0
	while k + 3 < bytes.size():
		var qx := (int(bytes[k]) << 8) | int(bytes[k + 1])
		var qy := (int(bytes[k + 2]) << 8) | int(bytes[k + 3])
		k += 4
		out.append(snappedf(float(qx) / 65535.0, 0.0001))
		out.append(snappedf(float(qy) / 65535.0, 0.0001))
	return out
