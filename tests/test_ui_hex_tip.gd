extends SceneTree

## 盘面格号小窗：点击才显示，片刻收起；点别处马上关闭，点新格马上替换。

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


func _all_ignore(node: Node) -> bool:
	if node is Control and (node as Control).mouse_filter != Control.MOUSE_FILTER_IGNORE:
		return false
	for c in node.get_children():
		if not _all_ignore(c):
			return false
	return true


func _run() -> void:
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	home.mode_name = "SOLO"
	home._start_game("fallschirmjaeger", "5.3")
	await process_frame
	var app = home.get_node("Main")
	var tip = app._hex_tip
	check("hex tip exists", tip != null, true)
	check("hex tip starts hidden", tip.visible, false)
	check("hex tip never takes mouse input", _all_ignore(tip), true)

	# 悬停不再显示
	app._on_hex_hovered("31.19")
	check("hover alone does not show the label", tip.visible, false)

	# 点击有地名格：显示地名 + 格号
	app._on_hex_clicked_tip("31.19")
	check("click shows the label", tip.visible, true)
	check("named hex shows a place name", tip._name_label.text != "", true)
	check("named hex shows the coordinate", tip._coord_label.text, "31.19")
	check("named hex label is single-line and compact", tip.size.y <= 28.0, true)
	check("box is a little larger than the text", tip.size.x > 18.0 + 20.0, true)
	check("label auto-hides after a moment", app._hex_tip_until > 0, true)

	# 再点另一格：马上替换为新的格号
	var first_until: int = app._hex_tip_until
	await create_timer(0.02).timeout
	app._on_hex_clicked_tip("1.18")
	check("clicking another hex keeps the label open", tip.visible, true)
	check("new hex replaces the old coordinate", tip._coord_label.text, "1.18")
	check("unnamed hex hides the name label", tip._name_label.visible, false)
	check("new click restarts the hide timer", app._hex_tip_until > first_until, true)

	# 点别处（非格子的鼠标按下）：马上关闭
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	app._input(press)
	check("clicking elsewhere closes the label immediately", tip.visible, false)

	# 片刻后自动收起
	app._on_hex_clicked_tip("31.19")
	check("click reopens the label", tip.visible, true)
	app._hex_tip_until = Time.get_ticks_msec() - 1
	app._update_hex_tip_timer()
	check("label hides after timeout", tip.visible, false)

	# 贴边翻转与屏内约束
	tip.set_content("Rotterdam", "31.19")
	var bounds := Vector2(896.0, 414.0)
	tip.place_near(Vector2(880.0, 400.0), bounds)
	check("near right edge flips left",
		tip.position.x + tip.size.x <= 880.0 and tip.position.x >= 4.0, true)
	check("near bottom edge flips above",
		tip.position.y + tip.size.y <= 400.0 and tip.position.y >= 4.0, true)
	tip.place_near(Vector2(0.0, 0.0), bounds)
	check("top-left stays inside bounds",
		tip.position.x >= 4.0 and tip.position.y >= 4.0, true)

	home.queue_free()
	await process_frame
	await process_frame
	print("UI HEX TIP fails=", fails)
	quit(int(fails > 0))