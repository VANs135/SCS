extends SceneTree

## UI-ISO-1：本机固定席位不随 active_side 切视角；PVE/联机/热座三条路径分开。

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
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	await process_frame
	check("shell loaded", app.state != null, true)

	app.state.active_side = "soviet"

	# SOLO：没有固定席位，跟随行动方。
	app.game_mode = "SOLO"
	app.local_side = ""
	check("solo follows the active side", app._viewer_side(), "soviet")
	check("solo sees both sides", app._side_can_see("soviet") and app._side_can_see("axis"), true)
	check("undeclared side stays hidden", app._side_can_see(""), false)

	# 同机 PVP：也是热座，仍跟随行动方。
	app.game_mode = "PVP"
	app.local_side = ""
	check("hot-seat PVP follows the active side", app._viewer_side(), "soviet")
	check("hot-seat PVP sees both sides", app._side_can_see("soviet") and app._side_can_see("axis"), true)

	# 联机固定席位：苏军行动时，本机执德军仍看德军。
	app.local_side = "axis"
	check("networked seat keeps its own view", app._viewer_side(), "axis")
	check("networked seat can see its own side", app._side_can_see("axis"), true)
	check("networked seat cannot see the opponent side", app._side_can_see("soviet"), false)

	# PVE：local_side 不覆盖玩家席，观察方始终是玩家。
	app.game_mode = "PVE"
	app.player_side = "soviet"
	app.ai_side = "axis"
	check("PVE keeps the human viewer", app._viewer_side(), "soviet")
	check("PVE human side is visible", app._side_can_see("soviet"), true)
	check("PVE AI side stays private", app._side_can_see("axis"), false)

	print("UI SIDE ISOLATION fails=%d" % fails)
	quit(1 if fails > 0 else 0)
