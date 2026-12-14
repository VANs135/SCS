extends SceneTree

## 剧本战场范围置灰：盘面 _out_area 必须恰好是 in_play_area 之外的格。
## INS 5.5 只开 A 42–51 / 8–18（10×11=110 格）；5.1 无范围，整图不灰。
## FJ 5.1 只开 col 1–20；罗斯托夫没有范围。

var fails := 0


func check(name: String, got, want) -> void:
	if got == want:
		print("PASS  ", name)
	else:
		fails += 1
		print("FAIL  ", name, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _boot(work: String, sid: String):
	var app = load("res://main.tscn").instantiate()
	app.work_id = work
	app.scenario_id = sid
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 6:
		await process_frame
	return app


func _drop(app) -> void:
	app.queue_free()
	for i in 3:
		await process_frame


func _run() -> void:
	var ins = await _boot("it-never-snows", "5.5")
	check("INS 5.5 has out-of-area hexes", ins.board._out_area.size(), 10896)
	check("INS 5.5 keeps the 10x11 play area",
		ins.state.hexes.size() - ins.board._out_area.size(), 110)
	await _drop(ins)

	var wide = await _boot("it-never-snows", "5.1")
	check("INS 5.1 has no play-area limit", wide.board._out_area.size(), 0)
	await _drop(wide)

	var fj = await _boot("fallschirmjaeger", "5.1")
	check("FJ 5.1 grays everything east of col 20", fj.board._out_area.size(), 1394)
	await _drop(fj)

	var ros = await _boot("rostov-41", "2.1")
	check("Rostov 2.1 has no play-area limit", ros.board._out_area.size(), 0)
	await _drop(ros)

	print("PLAY AREA fails=%d" % fails)
	quit(1 if fails > 0 else 0)