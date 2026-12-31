extends SceneTree

## BGM 进局回归（要真读剧本，所以和纯逻辑的 test_bgm.gd 分开）：
## SOLO 同机对局换边要换歌，PVE/联机固定本机这一方不换。

const BgmScript = preload("res://scripts/ui/bgm_player.gd")

var fails := 0
var checks := 0


func _ok(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		fails += 1
		print("  FAIL: ", msg)


func _init() -> void:
	call_deferred("_run")


func _open(mode: String, wid: String, side: String) -> Node:
	var app = load("res://main.tscn").instantiate()
	app.game_mode = mode
	app.work_id = wid
	app.player_side = side
	root.add_child(app)
	for i in 8:
		await process_frame
	return app


func _run() -> void:
	print("== BGM IN GAME ==")
	var app := await _open("SOLO", "fallschirmjaeger", "axis")
	_ok(BgmScript.instance.pools == ["axis", "fj_axis"], "SOLO 开场按行动方选池（实得 %s）"
		% str(BgmScript.instance.pools))
	var other := "allied" if str(app.state.active_side) == "axis" else "axis"
	app.state.active_side = other
	app._refresh()
	for i in 3:
		await process_frame
	var want: Array = ["allied"] if other == "allied" else ["axis", "fj_axis"]
	_ok(BgmScript.instance.pools == want, "SOLO 换到 %s 后换歌（实得 %s）" % [other, str(BgmScript.instance.pools)])
	app.queue_free()
	for i in 2:
		await process_frame

	var pve := await _open("PVE", "it-never-snows", "allied")
	_ok(BgmScript.instance.pools == ["allied", "ins_allied"], "PVE 玩家方选池（实得 %s）"
		% str(BgmScript.instance.pools))
	var fixed: Array = BgmScript.instance.pools.duplicate()
	pve.state.active_side = str(pve.ai_side)
	pve._refresh()
	for i in 3:
		await process_frame
	_ok(BgmScript.instance.pools == fixed, "PVE 轮到 AI 不换歌（实得 %s）" % str(BgmScript.instance.pools))
	pve.queue_free()

	print("== %d checks, %d fail ==" % [checks, fails])
	quit(0 if fails == 0 else 1)
