extends SceneTree

## 六处堆叠同时撤退时，撤退落点窗与指派撤退折损窗都必须把确认键留在 414 屏内。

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


func _settle(app) -> void:
	await process_frame
	app.choice_card.reset_size()
	await process_frame


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 8:
		await process_frame
	var st = app.state
	var uids: Array = []
	for uid in st.unit_state:
		if st.is_alive(str(uid)):
			uids.append(str(uid))
	check("at least 36 living units for six full stacks", uids.size() >= 36, true)
	if uids.size() < 36:
		quit(1)
		return

	app.choice_card.visible = true
	app._place_choice_card()
	app._cprefix = "def"
	app._cretreat_paths = {"def": {}, "atk": {}}
	app._cd = {"target": str(st.unit_state[uids[0]]["hex"])}

	# 选择撤退落点窗：六处堆叠、每处六枚算子。
	app.choice_title.text = "选择撤退 · 盟军"
	app.choice_sub.visible = true
	app.choice_sub.text = "撤退 1 格"
	app.choice_alt.visible = true
	app.choice_alt.text = "少退一格"
	app.choice_ok.text = "确认撤退"
	app.choice_note.visible = true
	app.choice_note.text = "点青环选择下一格；再点路径末格撤销。还需完成 6 枚。"
	app._clear_list()
	for i in 6:
		app._retreat_group_row("ABCDEF"[i], uids.slice(i * 6, i * 6 + 6))
	await _settle(app)
	check("six-stack retreat window stays compact", app.choice_card.size.y <= 370.0, true)
	check("six-stack retreat keeps confirm inside the 414px screen",
		app.choice_card.position.y + app.choice_card.size.y <= 414.0, true)
	check("retreat confirm button is on screen",
		app.choice_ok.get_global_rect().end.y <= 414.0, true)

	# 指派撤退折损窗：同样六处堆叠、每处六枚算子。
	app.choice_title.text = "盟军 · 指派撤退折损"
	app.choice_sub.visible = true
	app.choice_sub.text = "9.0b/9.0d：退不动或进入 EZOC 的每一格由拥有者指定承担单位"
	app.choice_alt.visible = false
	app.choice_ok.text = "确认"
	app.choice_note.visible = true
	app.choice_note.text = "盟军 · 每格 1 点"
	app._clear_list()
	for i in 6:
		app._retloss_group_row("ABCDEF"[i], uids.slice(i * 6, i * 6 + 6))
	await _settle(app)
	check("six-stack retreat-loss window stays compact", app.choice_card.size.y <= 340.0, true)
	check("six-stack retreat-loss keeps confirm inside the 414px screen",
		app.choice_card.position.y + app.choice_card.size.y <= 414.0, true)
	check("retreat-loss confirm button is on screen",
		app.choice_ok.get_global_rect().end.y <= 414.0, true)

	# 战后推进窗：六处堆叠各出一枚算子，窗口与确认键同样必须在 414 屏内。
	app.choice_title.text = "战后推进 · 盟军"
	app.choice_sub.visible = false
	app.choice_alt.visible = false
	app.choice_ok.text = "确认推进"
	app.choice_ok.disabled = false
	app._cadv = uids.slice(0, 6)
	app._cpaths = {}
	app._cd = {"ok": true, "target": str(st.unit_state[uids[0]]["hex"]),
		"attacker_ids": uids.slice(0, 6), "defender_ids": []}
	app._clear_list()
	for i in 6:
		app._advance_group_row("ABCDEF"[i], [uids[i]])
	app._fill_advance_note()
	app._place_choice_card()
	await _settle(app)
	app._place_choice_card()
	await process_frame
	check("six-stack advance window stays compact", app.choice_card.size.y <= 340.0, true)
	check("six-stack advance keeps confirm inside the 414px screen",
		app.choice_card.position.y + app.choice_card.size.y <= 414.0, true)
	check("advance confirm button is on screen",
		app.choice_ok.get_global_rect().end.y <= 414.0, true)

	quit(1 if fails > 0 else 0)