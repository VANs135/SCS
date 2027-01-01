extends SceneTree

## 离线席位 needs_resync 回归：掉线超宽限后不再生成/下发该席 committed，
## 重连 welcome 恢复全量并清标记；房主巡检发现席位回线后主动补 resync welcome。

const SessionScript = preload("res://scripts/net/match_session.gd")
const HostScript = preload("res://scripts/net/direct_host.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var pass_n := 0
var fail_n := 0


class FakeWs:
	extends RefCounted
	var sent: Array = []

	func get_ready_state() -> int:
		return WebSocketPeer.STATE_OPEN

	func send_text(text: String) -> int:
		sent.append(text)
		return OK

	func poll() -> void:
		pass


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _load_game() -> GameState:
	var gs := GameState.new()
	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://data/works/ic")):
		if gs.load_work("iron-curtain", "10.1", 101):
			return gs
	if gs.load_work("rostov-41", "2.2", 23):
		return gs
	return null


func _setup_session():
	var gs := _load_game()
	if gs == null:
		return null
	var sides: Array = gs.profile.side_ids() if gs.profile != null else []
	var sa := "nato" if sides.has("nato") else (str(sides[0]) if sides.size() > 0 else "a")
	var sb := "wp" if sides.has("wp") else (str(sides[1]) if sides.size() > 1 else "b")
	var s = SessionScript.new()
	var r: Dictionary = s.setup_new(gs, {"a": sa, "b": sb})
	if not bool(r.get("ok", false)):
		return null
	for seat in ["a", "b"]:
		s.mark_slim(seat)
		s.mark_delta(seat)
		s.note_welcome(seat, s.view_for(seat))
	return s


func _run() -> void:
	var s = _setup_session()
	check("会话初始化", s != null, true)
	if s == null:
		print("\nOFFLINE RESYNC  PASS=%d  FAIL=%d" % [pass_n, fail_n])
		quit(1)
		return
	# b 掉线：标记 needs_resync，不再生成 b 的 committed，也不保留旧增量基线。
	s.set_seat_offline("b", true)
	check("掉线席标记离线", s.offline_seats.has("b"), true)
	check("掉线席标记待重同步", s.seat_needs_resync("b"), true)
	check("掉线席旧增量基线清掉", s._last_sent_views.has("b"), false)
	s.seq += 1
	s.state.turn = int(s.state.turn) + 1
	var msgs: Dictionary = s._committed_for_seats([], false)
	check("掉线席不再生成 committed", msgs.has("b"), false)
	check("在线席仍生成 committed", msgs.has("a"), true)
	check("在线席继续走增量补丁",
		(msgs.get("a", {}) as Dictionary).has("viewPatch"), true)
	# 重连 welcome：全量基线重建，清离线/待重同步；下一笔继续发补丁且 baseSeq 对齐新基线。
	s.note_welcome("b", s.view_for("b"))
	check("welcome 清掉待重同步", s.seat_needs_resync("b"), false)
	check("welcome 清掉离线标记", s.offline_seats.has("b"), false)
	var base_seq := int(s.seq)
	s.seq += 1
	s.state.turn = int(s.state.turn) + 1
	var msgs2: Dictionary = s._committed_for_seats([], false)
	var msg_b: Dictionary = msgs2.get("b", {})
	check("重连席恢复收到 committed", not msg_b.is_empty(), true)
	check("重连席按新基线发补丁", msg_b.has("viewPatch"), true)
	check("重连席补丁 baseSeq 对齐", int(msg_b.get("baseSeq", -1)), base_seq)

	# DirectHost 巡检：中继席位回线后主动补 resync welcome，不等看门狗或下一笔提交。
	var host = HostScript.new()
	var s2 = _setup_session()
	check("巡检会话初始化", s2 != null, true)
	if s2 != null:
		host.session = s2
		host.match_id = str(s2.match_id)
		host.relay_mode = true
		host.resume_tokens["b"] = "resume-token"
		var ws := FakeWs.new()
		host.peers["b"] = {"ws": ws, "seat": "b", "authed": true,
			"last_seen": Time.get_ticks_msec()}
		host._relay_peers_online["b"] = true
		host._seat_seen_online["b"] = true
		s2.set_seat_offline("b", true)
		host._sync_session_presence()
		check("回线后清除离线标记", s2.offline_seats.has("b"), false)
		check("回线后清除待重同步", s2.seat_needs_resync("b"), false)
		check("回线后主动发送一条 welcome", ws.sent.size(), 1)
		var greeted := false
		if ws.sent.size() == 1:
			var parsed = JSON.parse_string(str(ws.sent[0]))
			greeted = parsed is Dictionary \
				and str((parsed as Dictionary).get("type", "")) == Proto.T_WELCOME \
				and str((parsed as Dictionary).get("reason", "")) == "resync"
		check("回线补发的是 resync welcome", greeted, true)
	print("\nOFFLINE RESYNC  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
