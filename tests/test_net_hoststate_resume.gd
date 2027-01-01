extends SceneTree

## 房主检查点与 restore_from_snapshot 共用恢复入口回归：
## - 中继房主可把当前对局压成 hoststate 文本并解码回同一快照；
## - restore_from_snapshot 可脱离原会话重建对局（席位/序号/局面/视图可用）；
## - 用检查点文档续开中继房主时沿用原房间、原 key 与原游标；
## - 空快照与内容清单不一致时明确失败。

const SessionScript = preload("res://scripts/net/match_session.gd")
const HostScript = preload("res://scripts/net/direct_host.gd")
const DirectScript = preload("res://scripts/net/direct_match.gd")

var pass_n := 0
var fail_n := 0


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var mid := "m_hoststate_%d" % int(Time.get_ticks_msec())
	var made: Dictionary = DirectScript.create_relay_host("rostov-41", "2.2", 23,
		{"a": "soviet", "b": "axis"}, "a", "user://net_hoststate_test", mid, get_root(),
		"http://127.0.0.1:1", {}, false)
	check("中继开房成功", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		print("  ", made.get("error", ""))
		_finish()
		return
	var host = made.get("host")
	var sess = host.session
	var host_obj = host.host
	# 推进一个可观察的虚拟局面（只测快照/恢复链路，不涉规则结算）。
	sess.seq = 7
	sess.state.turn = 3
	host_obj._relay_cursor = 5
	host_obj.relay_guest_keys["b"] = "guestkey_fixed_12345678"
	host_obj.relay_guest_key = "guestkey_fixed_12345678"

	var built: Dictionary = host_obj.build_host_state()
	check("构建房主检查点成功", bool(built.get("ok", false)), true)
	var text := str(built.get("state", ""))
	check("检查点文本非空", text.length() > 0, true)
	check("检查点不超上限", text.length() <= int(HostScript.RELAY_HOSTSTATE_MAX_CHARS), true)
	check("检查点带压缩前缀", text.begins_with(HostScript.RELAY_HOSTSTATE_PREFIX_GZ), true)
	var doc: Dictionary = HostScript.decode_host_state(text)
	check("检查点可解码", not doc.is_empty(), true)
	check("检查点序号一致", int(doc.get("seq", -1)), 7)
	check("检查点含原房间号", str(doc.get("room", "")), str(host_obj.relay_room))
	check("检查点含原房主 key", str(doc.get("hostKey", "")), str(host_obj.relay_host_key))
	check("检查点含原游标", int(doc.get("cursor", -1)), 5)

	var rr: Dictionary = SessionScript.restore_from_snapshot(doc.get("snapshot", {}), null, mid)
	check("restore_from_snapshot 成功", bool(rr.get("ok", false)), true)
	var restored = rr.get("session")
	check("恢复序号与检查点一致", int(rr.get("seq", -1)), 7)
	check("恢复局面内容一致", int(restored.state.turn), 3)
	check("恢复席位映射一致", str(restored.seat_side("b")), "axis")
	check("恢复后本席视图可用", not restored.view_for("a").is_empty(), true)
	check("恢复后 AI/席位上下文完整", restored.seats.size(), 2)

	# 续开中继房主：沿用原房间与 key，客机不用换邀请。
	var resumed: Dictionary = DirectScript.resume_relay_host(doc, get_root(), "http://127.0.0.1:1")
	check("resume_relay_host 成功", bool(resumed.get("ok", false)), true)
	if bool(resumed.get("ok", false)):
		var h2 = resumed.get("host")
		var h2_host = h2.host
		check("续开后沿用原房间号", str(h2_host.relay_room), str(host_obj.relay_room))
		check("续开后沿用原房主 key", str(h2_host.relay_host_key), str(host_obj.relay_host_key))
		check("续开后沿用原客席 key", str(h2_host.relay_guest_keys.get("b", "")), "guestkey_fixed_12345678")
		check("续开后沿用原游标", h2_host._relay_cursor, 5)
		check("续开后房主本席序号恢复", int(h2.client.seq), 7)
		check("续开后局面一致", int(h2.session.state.turn), 3)
		check("续开后标记 resumed", bool(resumed.get("resumed", false)), true)
		h2.stop()

	# 空快照与作品内容清单不一致都需明确拒绝。
	var empty_r: Dictionary = SessionScript.restore_from_snapshot({}, null, mid)
	check("空快照恢复失败", bool(empty_r.get("ok", false)), false)
	var bad_snap: Dictionary = (doc.get("snapshot", {}) as Dictionary).duplicate(true)
	var bad_content = bad_snap.get("content", {})
	if bad_content is Dictionary:
		(bad_content as Dictionary)["digest"] = "tampered-digest"
		bad_snap["content"] = bad_content
	var bad_r: Dictionary = SessionScript.restore_from_snapshot(bad_snap, null, mid)
	check("内容清单不一致恢复失败", bool(bad_r.get("ok", false)), false)
	check("内容不一致错误码", str(bad_r.get("code", "")), "PACK_MISMATCH")

	host.host.relay_room = ""
	host.stop()
	_finish()


func _finish() -> void:
	print("HOSTSTATE RESUME  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
