extends SceneTree

## INS 5.12：AI 盟军必须在空降阶段自己把第 1 回合的伞兵/滑翔机投下来。
## 这里直接驱动 SimpleAI；不启动主场景，避免网络/UI 依赖。

var fails := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _count(g, side: String) -> int:
	var n := 0
	for uid in g.unit_state:
		if g.is_alive(uid) and g.unit_side(uid) == side:
			n += 1
	return n


func _run() -> void:
	var g = load("res://scripts/core/game_state.gd").new()
	g.load_work("it-never-snows", "5.12", 11)
	check("5.12 B 区取源库三格",
		",".join(g.entry_area_hexes("B")),
		"E_Top.49.37,E_Top.51.37,E_Top.53.37")
	check("5.12 L 区只留 E 幅两格",
		",".join(g.entry_area_hexes("L")),
		"E_Bot.56.0,E_Bot.61.0")

	g.setup_active = false
	g.turn = 1
	g.active_side = "allied"
	g.phase = g.Phase.AIR_DROP
	g.begin_phase()
	check("第 1 回合空降名册 3 排", g.airdrop_rows().size(), 3)
	check("第 1 回合空降 16 枚", g.airdrop_roster().size(), 16)

	var ai = load("res://scripts/ai/simple_ai.gd").new()
	ai.setup(g, "allied")
	ai.begin_half_turn()
	var acted := 0
	for i in 40:
		var r: Dictionary = ai.step()
		if not bool(r.get("acted", false)):
			break
		acted += 1
	check("AI 至少执行 16 次空降动作", acted >= 16, true)
	check("第 1 回合空降名册清空", g.airdrop_rows().size(), 0)
	check("盟军 16 枚空降算子已上图", _count(g, "allied"), 16)
	print("DONE fails=", fails)
	quit()
