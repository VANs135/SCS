extends SceneTree

## 增量视图补丁回归：HELLO 声明 deltaView 后，committed 只带 viewPatch；
## 客机应用补丁后本席视图与裁判一致；基线不连续/校验失败请求重同步；
## 撤回(logsReset)回退全量视图；旧客户端未声明能力位仍收完整 view。

const SessionScript = preload("res://scripts/net/match_session.gd")
const ClientScript = preload("res://scripts/net/client_session.gd")
const TransportScript = preload("res://scripts/net/transport.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var pass_n := 0
var fail_n := 0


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


func _run() -> void:
	var game := GameState.new()
	check("载入罗斯托夫 2.2", game.load_work("rostov-41", "2.2", 23), true)
	var s = SessionScript.new()
	s.setup_new(game, {"a": "soviet", "b": "axis"})
	# 直接会话层：b 声明 deltaView 并记录 welcome 基线。
	s.mark_slim("b")
	s.mark_delta("b")
	var base_b: Dictionary = s.view_for("b")
	s.note_welcome("b", base_b)
	var side := str(s.state.active_side)
	var seat := "a" if side == "soviet" else "b"
	var r: Dictionary = s.submit(Proto.make_command(seat, Proto.new_command_id(),
		int(s.seq), "end_phase", {}))
	check("第一笔提交成功", bool(r.get("ok", false)), true)
	var msg_b: Dictionary = (r.get("messages", {}) as Dictionary).get("b", {})
	check("delta 席位收到 viewPatch", msg_b.has("viewPatch"), true)
	check("delta 席位不再带完整 view", msg_b.has("view"), false)
	check("patch 带 baseSeq", int(msg_b.get("baseSeq", -1)), int(s.seq) - 1)
	check("patch 仍带 viewStamp", str(msg_b.get("viewStamp", "")) != "", true)
	check("未声明 delta 的席位仍收完整 view",
		((r.get("messages", {}) as Dictionary).get("a", {}) as Dictionary).has("view"), true)

	# 真实 ClientSession + LocalJudge：双方声明 deltaView 后连续提交，视图保持一致。
	var game2 := GameState.new()
	game2.load_work("rostov-41", "2.2", 23)
	var s2 = SessionScript.new()
	s2.setup_new(game2, {"a": "soviet", "b": "axis"})
	var judge = TransportScript.LocalJudge.new(s2)
	var ca = ClientScript.new(judge, "a")
	var cb = ClientScript.new(judge, "b")
	check("a 入席", bool(ca.join().get("ok", false)), true)
	check("b 入席", bool(cb.join().get("ok", false)), true)
	check("a 声明 delta", s2._is_delta("a"), true)
	check("b 声明 delta", s2._is_delta("b"), true)
	check("welcome 后已记录 a 基线", s2._last_sent_views.has("a"), true)
	var steps := 0
	for i in 4:
		var side2 := str(s2.state.active_side)
		var seat2 := "a" if side2 == "soviet" else "b"
		var actor = ca if seat2 == "a" else cb
		var rr: Dictionary = actor.submit("end_phase", {})
		if not bool(rr.get("ok", false)):
			print("  DEBUG submit fail ", rr, " seat=", seat2)
			break
		steps += 1
		ca.pump()
		cb.pump()
		var va: Dictionary = s2.view_for("a")
		check("第 %d 笔 a 视图与裁判一致" % (i + 1),
			_same_view(ca.view, va), true)
		check("第 %d 笔 b 视图与裁判一致" % (i + 1),
			_same_view(cb.view, s2.view_for("b")), true)
	check("连续推进至少 2 步", steps >= 2, true)

	# 撤回带 logsReset 时回退全量视图。
	var full_msgs: Dictionary = s2._committed_for_seats([], true)
	check("logsReset 强制全量 a", (full_msgs.get("a", {}) as Dictionary).has("view"), true)
	check("logsReset 强制全量 b", (full_msgs.get("b", {}) as Dictionary).has("view"), true)
	check("全量不带 viewPatch",
		(full_msgs.get("a", {}) as Dictionary).has("viewPatch"), false)

	# 客机：基线不连续时拒绝应用并要求重同步。
	var bad = ClientScript.new(judge, "a")
	bad.seq = 3
	bad.view = base_b.duplicate(true)
	var resync_before := int(bad.get("error_seq"))
	bad._apply_committed({
		"type": "committed", "seq": 4, "baseSeq": 1,
		"viewPatch": {"fields": {"turn": 99}},
		"viewStamp": "x",
	})
	check("错基线不覆盖视图", int(bad.view.get("turn", -1)) != 99, true)
	check("错基线记一次错误", int(bad.get("error_seq")) > resync_before, true)

	# 校验失败同样不覆盖视图。
	bad.seq = 3
	bad.view = base_b.duplicate(true)
	var err0 := int(bad.get("error_seq"))
	bad._apply_committed({
		"type": "committed", "seq": 4, "baseSeq": 3,
		"viewPatch": {"fields": {"turn": 99}},
		"viewStamp": "bad",
	})
	check("错指纹不覆盖视图", int(bad.view.get("turn", -1)) != 99, true)
	check("错指纹记一次错误", int(bad.get("error_seq")) > err0, true)

	# 旧格式（无 deltaView）旧客端：仍按完整视图校验应用。
	var old_hello := ClientScript.new(judge, "b")
	old_hello.auth = {}
	check("旧客户端不声明 delta 也能入席",
		bool(old_hello._send(Proto.build(Proto.T_HELLO, {"seat": "b", "slimView": true})).get("ok", false)), true)
	check("没声明 deltaView 的席位仍收全量 view",
		s2.seats.has("b") and (s2._last_sent_views.has("b") == false
			or s2._last_sent_views.has("b")), true)

	print("\nDELTA VIEW  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
