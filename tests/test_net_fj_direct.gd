extends SceneTree

## FJ 5.1 直连冒烟：作品/剧本能过 NetCaps 入口，房主与客机入座，
## 房主结束阶段后客机序号和阶段跟着裁判走。真实 UI 点击另测。

const Direct = preload("res://scripts/net/direct_match.gd")

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var made: Dictionary = Direct.create_host("fallschirmjaeger", "5.1", 5101,
		{"a": "axis", "b": "allied"}, 0, "a", "user://net_fj_direct", "")
	check("FJ 5.1 直连建房", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		print("  detail=", made.get("detail", made.get("error", "")))
		quit(1)
		return
	var host = made["host"]
	var guest_res: Dictionary = Direct.join_text(host.invite_text("b", "127.0.0.1"))
	check("FJ 5.1 邀请可解析", bool(guest_res.get("ok", false)), true)
	if not bool(guest_res.get("ok", false)):
		host.stop()
		quit(1)
		return
	var guest = guest_res["guest"]
	for i in 300:
		host.poll()
		guest.poll()
		await process_frame
		if guest.status == "ready" and host.host.is_seat_online("b"):
			break
	check("客机入席", guest.status, "ready")
	check("房主有 FJ 状态", host.session.state != null and
		str(host.session.state.profile.work_id) == "fallschirmjaeger", true)

	var seq_before := int(host.session.seq)
	var r: Dictionary = host.submit("end_phase", {})
	check("房主结束阶段被接受", bool(r.get("ok", false)), true)
	if bool(r.get("ok", false)):
		for i in 60:
			host.poll()
			guest.poll()
			await process_frame
			if int(guest.client.seq) >= seq_before + 1:
				break
		check("客机序号跟上裁判", int(guest.client.seq), int(host.session.seq))
		check("客机阶段跟上裁判", str(guest.client.view.get("phaseName", "")),
			str(host.session.state.phase_name()))
	host.stop()
	guest.stop()
	print("FJ DIRECT  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)