extends SceneTree

## 玩家批量事务 T_COMMAND_BATCH 回归：
## - 批内多条命令逐条执行、一次落盘/投影/广播，回执带 seqFrom/seqTo 连续区间；
## - 任一条失败整批回滚（序号/局面/回执/撤销栈都不留半修改）；
## - 命中决策/阶段等边界立即截断，返回 executed/remaining；
## - 客机 ClientSession 接受连续序号区间，缺口仍拒绝并请求重同步。

const SessionScript = preload("res://scripts/net/match_session.gd")
const ClientScript = preload("res://scripts/net/client_session.gd")
const HostScript = preload("res://scripts/net/direct_host.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var pass_n := 0
var fail_n := 0


class DummyTransport:
	extends RefCounted
	func send(_msg, _opts = null) -> Dictionary:
		return {"ok": true}
	func poll(_opts = null) -> Array:
		return []


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _same_view(a: Dictionary, b: Dictionary) -> bool:
	return Proto.canonical(a) == Proto.canonical(b)


func _item(cid: String, kind: String, payload: Dictionary) -> Dictionary:
	return Proto.make_batch_item(cid, kind, payload)


func _run() -> void:
	var st := GameState.new()
	check("载入 FJ 5.3", st.load_work("fallschirmjaeger", "5.3", 5301), true)
	var side := str(st.active_side)
	var other := ""
	if st.profile != null:
		for raw in st.profile.side_ids():
			if str(raw) != side:
				other = str(raw)
				break
	if other == "":
		other = "b" if side == "a" else "a"
	var s = SessionScript.new()
	var sr: Dictionary = s.setup_new(st, {"a": side, "b": other}, null, "fallschirmjaeger", "5.3")
	check("会话初始化", bool(sr.get("ok", false)), true)
	for seat in ["a", "b"]:
		s.mark_slim(seat)
		s.mark_delta(seat)
		s.mark_batch(seat)
		s.note_welcome(seat, s.view_for(seat))
	var uid := ""
	for raw_uid in s.state.unit_state.keys():
		if str((s.state.unit_state[raw_uid] as Dictionary).get("hex", "")) != "":
			uid = str(raw_uid)
			break
	if uid == "":
		for raw_uid in s.state.unit_defs.keys():
			uid = str(raw_uid)
			break
	check("找到承压单位", uid != "", true)

	# 协议层接受 command_batch 信封。
	var env: Dictionary = Proto.validate(Proto.make_command_batch("a", s.seq, []))
	check("协议识别 command_batch", str(env.get("type", "")), Proto.T_COMMAND_BATCH)

	# 正常批量：3 条 finish_move 一次执行、一次投影。
	var base := int(s.seq)
	var old_view_b: Dictionary = s.view_for("b")
	var old_undo_n := int(s.state.undo_stack.size())
	var items := [
		_item("batch_ic_%d_1" % base, "finish_move", {"unitIds": [uid]}),
		_item("batch_ic_%d_2" % base, "finish_move", {"unitIds": [uid]}),
		_item("batch_ic_%d_3" % base, "finish_move", {"unitIds": [uid]}),
	]
	var r: Dictionary = s.submit(Proto.make_command_batch("a", s.seq, items))
	check("批量提交成功", bool(r.get("ok", false)), true)
	if not bool(r.get("ok", false)):
		print("  detail=", str(r.get("detail", "")), " code=", str(r.get("code", "")))
	check("批内执行 3 条", int(r.get("executed", -1)), 3)
	check("批边界返回区间起点", int(r.get("seqFrom", -1)), base + 1)
	check("批边界返回区间终点", int(r.get("seqTo", -1)), base + 3)
	check("序号推进到区间终点", int(s.seq), base + 3)
	check("批内无剩余未执行", int(r.get("remaining", -1)), 0)
	check("三条命令各留回执", s.receipts.has("batch_ic_%d_1" % base) \
		and s.receipts.has("batch_ic_%d_2" % base) and s.receipts.has("batch_ic_%d_3" % base), true)
	var msgs: Dictionary = r.get("messages", {})
	var msg_b: Dictionary = msgs.get("b", {})
	check("各席只收一条批量广播", msgs.size(), 2)
	check("批量消息带 seqFrom", int(msg_b.get("seqFrom", -1)), base + 1)
	check("批量消息带 seqTo", int(msg_b.get("seqTo", -1)), base + 3)
	check("批量消息序号为终点", int(msg_b.get("seq", -1)), base + 3)
	check("批量消息仍走增量补丁", msg_b.has("viewPatch"), true)
	check("批量消息补丁基线为批前序号", int(msg_b.get("baseSeq", -1)), base)

	# 客机接受连续区间并应用补丁。
	var c = ClientScript.new(null, "b")
	c.seq = base
	c.view = old_view_b.duplicate(true)
	c.side = str(s.seat_side("b"))
	c.consume_view_change()
	c._apply_committed(msg_b)
	check("客机接受批量连续区间", int(c.seq), base + 3)
	check("客机批量应用后无错误", c.last_error, "")
	check("客机批量应用后视图一致", _same_view(c.view, s.view_for("b")), true)
	var change: Dictionary = c.consume_view_change()
	check("客机批量视图变化按增量记录", bool(change.get("full", true)), false)

	# 区间不连续（缺了前一条）仍拒绝并请求重同步。
	var c_gap = ClientScript.new(DummyTransport.new(), "b")
	c_gap.seq = base + 1
	c_gap.view = old_view_b.duplicate(true)
	c_gap._apply_committed(msg_b)
	check("客机拒绝不连续批量区间", c_gap.seq, base + 1)
	check("客机缺口触发重同步提示", c_gap.last_error != "", true)

	# 失败整批回滚：第二条 move 目标非法，整批不留修改。
	var before_seq := int(s.seq)
	var before_view_b: Dictionary = s.view_for("b")
	var before_receipts: int = (s.receipts as Dictionary).size()
	var before_undo: int = (s.state.undo_stack as Array).size()
	var bad_items := [
		_item("batch_bad_%d_1" % before_seq, "finish_move", {"unitIds": [uid]}),
		_item("batch_bad_%d_2" % before_seq, "move", {"target": "ZZZZ", "unitIds": [uid]}),
	]
	var rb: Dictionary = s.submit(Proto.make_command_batch("a", s.seq, bad_items))
	check("批内有非法命令整批失败", bool(rb.get("ok", false)), false)
	check("批失败序号不变", int(s.seq), before_seq)
	check("批失败回执无残留", s.receipts.size(), before_receipts)
	check("批失败已执行命令回执也回滚",
		s.receipts.has("batch_bad_%d_1" % before_seq), false)
	check("批失败局面回滚", _same_view(s.view_for("b"), before_view_b), true)
	check("批失败撤销栈回滚", s.state.undo_stack.size(), before_undo)

	# 批内重复 commandId 直接拒绝。
	var dup_items := [
		_item("batch_dup_%d_1" % before_seq, "finish_move", {"unitIds": [uid]}),
		_item("batch_dup_%d_1" % before_seq, "finish_move", {"unitIds": [uid]}),
	]
	var rd: Dictionary = s.submit(Proto.make_command_batch("a", s.seq, dup_items))
	check("批内重复编号被拒", str(rd.get("code", "")), Proto.ERR_DUP_CONFLICT)
	check("重复编号拒绝不改序号", int(s.seq), before_seq)

	# 过期 expectedSeq 拒绝。
	var stale: Dictionary = s.submit(Proto.make_command_batch("a", s.seq - 1, [
		_item("batch_stale_%d_1" % before_seq, "finish_move", {"unitIds": [uid]})]))
	check("批量 expectedSeq 过期被拒", str(stale.get("code", "")), Proto.ERR_STALE_SEQ)
	check("过期批量不改序号", int(s.seq), before_seq)

	# 命中阶段边界立即截断：第二条 end_phase 是边界命令，第三条不再执行。
	var boundary_items := [
		_item("batch_bnd_%d_1" % before_seq, "finish_move", {"unitIds": [uid]}),
		_item("batch_bnd_%d_2" % before_seq, "end_phase", {}),
		_item("batch_bnd_%d_3" % before_seq, "finish_move", {"unitIds": [uid]}),
	]
	var rbd: Dictionary = s.submit(Proto.make_command_batch("a", s.seq, boundary_items))
	check("含边界批量提交成功", bool(rbd.get("ok", false)), true)
	if bool(rbd.get("ok", false)):
		check("边界截断已执行 2 条", int(rbd.get("executed", -1)), 2)
		check("边界标记为真", bool(rbd.get("boundary", false)), true)
		check("边界后剩余 1 条未执行", int(rbd.get("remaining", -1)), 1)
		check("边界截断序号只推进 2", int(s.seq), before_seq + 2)
		check("被截断的第三条无回执", s.receipts.has("batch_bnd_%d_3" % before_seq), false)
		check("边界消息带 remaining",
			int((((rbd.get("messages", {}) as Dictionary).get("b", {}) as Dictionary)
				.get("remaining", -1))), 1)

	# 房主本机入口也接受批量事务并分发消息。
	var host = HostScript.new()
	host.session = s
	host.match_id = str(s.match_id)
	host.local_attach("a")
	var ls: Dictionary = host.local_send("a", Proto.make_command_batch("a", s.seq, [
		_item("batch_loc_%d_1" % int(s.seq), "finish_move", {"unitIds": [uid]})]))
	check("房主本机入口接受批量事务", bool(ls.get("ok", false)), true)
	check("房主本机批量推进序号", int(s.seq), before_seq + 3)

	print("\nCOMMAND BATCH  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
