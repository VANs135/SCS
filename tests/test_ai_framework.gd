extends SceneTree

## PVE UI/接口框架：难度档位、指挥官门面、顶栏只读状态和开局传递。
## 不验证新的 AI 决策质量；基线仍是 SimpleAI。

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


func _run() -> void:
	var diff = load("res://scripts/ai/ai_difficulty.gd")
	check("difficulty default is veteran", diff.normalize(""), "veteran")
	check("difficulty accepts Chinese label", diff.normalize("王牌"), "ace")
	check("difficulty keeps four ordered ids", diff.ORDER, ["recruit", "veteran", "ace", "historical"])
	check("difficulty labels stay in sync", diff.label("recruit"), "新兵")

	var app = load("res://main.tscn").instantiate()
	app.game_mode = "PVE"
	app.ai_difficulty = "ace"
	app.ai_delay = 0.0
	root.add_child(app)
	await process_frame
	await process_frame

	check("commander wraps the baseline brain", app.ai.brain != null, true)
	check("commander carries the selected difficulty", app.ai.difficulty, "ace")
	check("PVE top bar shows the AI state", app.ai_chip.visible, true)
	check("AI state names the difficulty", app.ai_chip_label.text.contains("王牌"), true)
	# tooltip（难度 + 上一行动）只在芯片能接收鼠标悬停时才弹。
	check("AI state chip accepts hover for its tooltip",
		app.ai_chip.mouse_filter != Control.MOUSE_FILTER_IGNORE, true)
	check("base work brief is still the empty default",
		WorkProfile.new().ai_brief(null, "").is_empty(), true)
	if app.ai.state != null:
		check("default work exposes a brief", app.ai.brief().is_empty(), false)
	app.ai.defer_moves = true
	check("commander passes defer_moves through", app.ai.brain.defer_moves, true)
	app.ai.defer_moves = false
	check("commander clears defer_moves", app.ai.brain.defer_moves, false)
	app.game_mode = "SOLO"
	app._refresh()
	check("SOLO hides the AI state", app.ai_chip.visible, false)
	app.queue_free()
	await process_frame

	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	home._goto("solo")
	home._choose_mode("solo", "PVE")
	check("side page offers AI difficulty", home.page, "side")
	var panel: Node = home.page_root.find_child("AiDifficultyPanel", true, false)
	check("side page draws the difficulty block", panel != null, true)
	check("side page has all four tiers",
		home.page_root.find_children("AiDiff_*", "Panel", true, false).size(), 4)
	home._set_ai_difficulty("ace")
	check("difficulty click is recorded", home.ai_difficulty, "ace")
	check("difficulty rebuild keeps the page", home.page, "side")
	check("the selected tier is on the rebuilt page",
		home.page_root.find_child("AiDiff_ace", true, false) != null, true)
	home._set_ai_difficulty("史实")
	check("historical selection survives rebuild",home.ai_difficulty,"historical")
	home.queue_free()
	await process_frame

	if fails > 0:
		print("FAILED ", fails)
		quit(1)
	else:
		print("ALL PASS")
		quit(0)
