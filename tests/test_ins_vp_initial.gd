extends SceneTree

## INS 5.3–5.8：开局胜利点归属与 5.6 胜利条件原文。
## 规则口径：剧本没有写「中立」的胜利点，开局必须归某一方；
## 5.6 原文 "Winner is whoever controls the northern part of the Arnhem Road Bridge."，
## 桥北桥头 A.49.6 由弗罗斯特 2 Para 据守，开局应归盟军，不是德军。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _open(sid: String) -> Node:
	var app = load("res://main.tscn").instantiate()
	app.game_mode = "SOLO"
	app.work_id = "it-never-snows"
	app.scenario_id = sid
	root.add_child(app)
	return app


func _run() -> void:
	# 5.6：桥北桥头 A.49.6 开局盟军控制
	var a6 = _open("5.6")
	for i in 6:
		await process_frame
	var s6 = a6.state
	check("5.6 胜利点只有 A.49.6", s6.profile.vp_map_hexes(s6), ["A.49.6"])
	check("5.6 桥北桥头开局归盟军", s6.control_of("A.49.6"), "allied")
	check("5.6 胜利条件原文",
		str(s6.scenario.get("victory", {}).get("text", [])[0]),
		"Winner is whoever controls the northern part of the Arnhem Road Bridge.")
	a6.queue_free()
	await process_frame

	# 5.7：五处目标开局归德军，盟军须夺取
	var a7 = _open("5.7")
	for i in 6:
		await process_frame
	var s7 = a7.state
	var vp7: Array = s7.profile.vp_map_hexes(s7)
	check("5.7 五处胜利点", vp7.size(), 5)
	for hx in vp7:
		check("5.7 %s 开局归德军" % hx, s7.control_of(hx), "german")
	a7.queue_free()
	await process_frame

	# 5.8：乌登、席延德尔与两座桥开局都在盟军手里，德军须夺取
	var a8 = _open("5.8")
	for i in 6:
		await process_frame
	var s8 = a8.state
	var vp8: Array = s8.profile.vp_map_hexes(s8)
	check("5.8 六处胜利点", vp8.size(), 6)
	for hx in vp8:
		check("5.8 %s 开局归盟军" % hx, s8.control_of(hx), "allied")
	a8.queue_free()
	await process_frame

	# 5.3/5.4 用 4.0 战役胜利，没有格级胜利点，不应生成 VP 图层
	for sid in ["5.3", "5.4"]:
		var a = _open(sid)
		for i in 4:
			await process_frame
		check("%s 无格级胜利点" % sid, a.state.profile.vp_map_hexes(a.state).size(), 0)
		a.queue_free()
		await process_frame

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)
