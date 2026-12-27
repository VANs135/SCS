extends SceneTree

const LocationText = preload("res://scripts/ui/location_text.gd")
var fails := 0
var app


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _init() -> void:
	call_deferred("_run")


func _settle(n := 6) -> void:
	for i in n:
		await process_frame


func _open(work: String, scenario: String, side: String):
	var a = load("res://main.tscn").instantiate()
	a.work_id = work
	a.scenario_id = scenario
	a.game_mode = "SOLO"
	a.player_side = side
	a.game_seed = 1944
	root.add_child(a)
	await _settle()
	return a


func _close(a) -> void:
	a.queue_free()
	await process_frame


func _first_hex_link(node: Node) -> Array:
	var re := RegEx.new()
	re.compile("\\[url=hex:([^\\]]+)\\]")
	for child in node.find_children("*", "", true, false):
		if child is LocationText:
			var m := re.search(child._label.text)
			if m != null:
				return [child, m.get_string(1)]
	return [null, ""]


func _case(work: String, scenario: String, side: String, tag: String) -> void:
	var a = await _open(work, scenario, side)
	a._open_victory_detail()
	await _settle(4)
	var gw = a._ensure_guide_window()
	check(tag + " 胜利窗口打开", gw.visible)
	check(tag + " 副标题提示可点击定位", str(gw._subtitle_label.text).contains("点击带下划线的格号或地名可定位"))
	var pair := _first_hex_link(gw._body)
	var line = pair[0]
	var hx := str(pair[1])
	check(tag + " 胜利窗口含可点击格号/地名链接", line != null and hx != "" and a.state.hexes.has(hx))
	var before_units: Dictionary = a.state.unit_state.duplicate(true)
	var before_rev: int = a.state.state_revision
	if line != null and hx != "":
		line._clicked("hex:" + hx)
	check(tag + " 点击链接后关闭胜利窗口", not gw.visible)
	check(tag + " 点击链接定位到盘面目标格", a.board.victory_focus == hx)
	var cell: Dictionary = a.state.hexes.get(hx, {})
	check(tag + " 定位后镜头移向目标格", a.board.view_center.distance_to(
		Vector2(float(cell.get("cx", 0.0)), float(cell.get("cy", 0.0)))) < 1.0)
	check(tag + " 点击链接不改动局面", a.state.unit_state == before_units
		and a.state.state_revision == before_rev)
	await _close(a)


func _run() -> void:
	await _case("autumn-for-barbarossa", "5.0", "axis", "AFB 5.0 VP 地点")
	await _case("fallschirmjaeger", "5.1", "axis", "FJ 5.1 计分桥梁")
	await _case("it-never-snows", "5.6", "allied", "INS 5.6 桥头目标")
	await _case("it-never-snows", "5.12", "allied", "INS 5.12 胜利监视")
	await _case("rostov-41", "2.1", "axis", "ROS 2.1 VP 地点")
	# 目标原文没有具体格号时，不应提示“点击定位”。
	var a = await _open("it-never-snows", "5.5", "allied")
	a._open_victory_detail()
	await _settle(4)
	var gw = a._ensure_guide_window()
	check("INS 5.5 无具体格号目标不误提示定位", not str(gw._subtitle_label.text).contains("点击带下划线"))
	await _close(a)
	print("VICTORY LOCATION LINKS FAILS=%d" % fails)
	quit(1 if fails > 0 else 0)