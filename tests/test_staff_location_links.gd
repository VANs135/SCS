extends SceneTree

const Links = preload("res://scripts/ui/location_links.gd")
const LocationText = preload("res://scripts/ui/location_text.gd")
const Consult = preload("res://scripts/ui/staff_consult.gd")
const Service = preload("res://scripts/ai/deepseek_staff.gd")
const Staff = preload("res://scripts/ai/ai_staff.gd")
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


func _run() -> void:
	# INS 5.1: 格号各种写法、地名、中文别名、战役桥梁标签。
	var ins = await _open("it-never-snows", "5.1", "allied")
	var ls := Links.new()
	ls.sync(ins.state)
	var e_coord: String = ls.resolve("E42.21")
	check("INS 无前缀收拢的格号可定位", e_coord != "" and ins.state.hexes.has(e_coord))
	check("INS E_Top 原格号同键", ls.resolve("E_Top.42.21") == e_coord and ls.resolve("E.42.21") == e_coord)
	var eh: String = ls.resolve("Eindhoven")
	check("INS 英文地名解析", eh != "" and ins.state.hexes.has(eh))
	check("INS 中文别名解析到同格", ls.resolve("埃因霍温") == eh)
	var son: String = ls.resolve("松镇桥")
	check("INS 松镇桥解析到桥格", son in ["E_Top.55.24", "E_Top.54.24"])
	check("INS 松桥/Son桥别名", ls.resolve("松桥") == son and ls.resolve("Son桥") == son)
	var arn: String = ls.resolve("安恒桥")
	check("INS 安恒桥解析到安恒公路桥", arn != "" and ls.resolve("安恒公路桥") == arn)
	check("INS 要点地名带坐标显示", Staff.place_label(ins.state, son) == "松镇桥（%s）" % Staff.display_coord(son))
	check("INS A.48.5 与 A48.05 同键", ls.resolve("A.48.5") == ls.resolve("A48.05") and ins.state.hexes.has(ls.resolve("A.48.5")))
	var code: String = ls.bbcode("从埃因霍温经 E42.21 到 Son，别把 Sonny 当 Son；[注]")
	check("格号和地名都转成链接", code.contains("[url=hex:" + e_coord + "]E42.21[/url]")
		and code.contains("]埃因霍温[/url]") and code.contains("]Son[/url]"))
	check("Son 不误伤 Sonny 且保留原文", code.contains("Sonny") and not "]Son[/url]ny" in code)
	check("BBCode 方括号被转义", code.contains("[lb]注]") and not "[注]" in code)
	check("链接文字不替换原文", ls.bbcode("E42.21") == "[url=hex:%s]E42.21[/url]" % e_coord)
	# 参谋室文本：.text 仍是纯文本，点击链接定位到盘面并标出该格。
	var dock = ins.staff_dock
	dock.card.show()
	var sample := "建议先控安恒桥，再看 E42.21。"
	dock.response.text = sample
	check("参谋文本保留纯文本读写", dock.response.text == sample)
	check("参谋文本内部已生成链接", "[url=hex:" in dock.response._label.text)
	check("有链接的参谋文本带定位提示", dock.response._label.tooltip_text != "")
	dock.response.text = "没有格号也没有地名"
	check("无链接的参谋文本不带定位提示", dock.response._label.tooltip_text == "")
	dock.response.text = sample
	var before_center: Vector2 = ins.board.view_center
	var before_units: Dictionary = ins.state.unit_state.duplicate(true)
	var before_rev: int = ins.state.state_revision
	dock.response._clicked("hex:" + arn)
	check("点击参谋文本中的地名定位", ins.board.victory_focus == arn)
	var arn_cell: Dictionary = ins.state.hexes[arn]
	check("定位后镜头移到该格", ins.board.view_center.distance_to(Vector2(float(arn_cell.cx), float(arn_cell.cy))) < 1.0
		or ins.board.view_center != before_center)
	check("点击链接不改动游戏状态", ins.state.unit_state == before_units and ins.state.state_revision == before_rev)
	var min_size: Vector2 = dock.response.get_combined_minimum_size()
	check("富文本行有正常高度", min_size.y > 0.0)
	# 参谋室（DeepSeek 咨询）里的军情行与回答行同样可点。
	var picked := [""]
	var gw = ins._ensure_guide_window()
	var ui := Consult.new()
	gw._body.add_child(ui)
	ui.setup(Service.new(), [{"kind": "guard", "hex": arn, "at": "安恒公路桥", "empty": true}],
		func(): return true, func(_uid, hx): picked[0] = hx, Callable(), ins.state)
	var event_line: LocationText = null
	for child in ui.get_children():
		if child is LocationText:
			event_line = child
			break
	check("参谋室军情行生成链接", event_line != null and "[url=hex:" in event_line._label.text)
	if event_line != null:
		event_line._clicked("hex:" + arn)
	check("参谋室军情行点击定位", picked[0] == arn)
	ui._answer.text = "请优先控制松镇桥。"
	check("参谋室回答含地名链接", "[url=hex:" in ui._answer._label.text)
	ui._answer._clicked("hex:" + son)
	check("参谋室回答点击定位", picked[0] == son)
	ui.queue_free()
	# 行军/结束确认里的 AI 军情行也走同一套链接。
	var alert_picked := [""]
	gw.open_sections("行军确认", "关闭后保留当前部署，等待您的命令",
		[{"items": ["5_II_2FJR 位于 E42.21，建议先控安恒桥。"]}], "", ins.state,
		func(hx): alert_picked[0] = hx)
	await process_frame
	var alert_line: LocationText = null
	for child in gw._body.get_children():
		if child is LocationText:
			alert_line = child
			break
	check("确认窗军情行生成链接", alert_line != null and "[url=hex:" in alert_line._label.text)
	if alert_line != null:
		alert_line._clicked("hex:" + arn)
	check("确认窗军情行点击后定位并关窗", alert_picked[0] == arn and not gw.visible)
	dock.card.hide()
	await _close(ins)

	# FJ 5.3: 中文桥名/机场名与荷兰地名。
	var fj = await _open("fallschirmjaeger", "5.3", "axis")
	var fl := Links.new()
	fl.sync(fj.state)
	var dord: String = fl.resolve("多德雷赫特公路／铁路桥")
	check("FJ 多德雷赫特桥解析到桥格", dord in ["13.19", "14.19"])
	check("FJ 多德雷赫特桥别名", fl.resolve("多德雷赫特桥") == dord)
	check("FJ 瓦尔港与 Waalhaven 同格", fl.resolve("瓦尔港") == "30.24" and fl.resolve("Waalhaven") == "30.24")
	check("FJ 荷兰地名", fl.resolve("Dordrecht") != "" and fl.resolve("多德雷赫特") == fl.resolve("Dordrecht"))
	check("FJ 桥名带括号格号", Staff.place_label(fj.state, "13.19") == "多德雷赫特公路／铁路桥（13.19）")
	check("FJ 村镇地名带括号格号", Staff.place_label(fj.state, "1.28") == "Zevenbergschen Hoek（1.28）")
	check("FJ 桥名与格号文本均可点击",
		fl.bbcode("先控多德雷赫特公路／铁路桥（13.19）。").contains("[url=hex:13.19]13.19[/url]")
		and fl.bbcode("先控多德雷赫特公路／铁路桥（13.19）。").contains("[url=hex:13.19]多德雷赫特公路／铁路桥[/url]"))
	await _close(fj)

	# ROS 2.1: 两位行号、前导零、城市与中文别名。
	var ros = await _open("rostov-41", "2.1", "axis")
	var rl := Links.new()
	rl.sync(ros.state)
	check("ROS 36.02 解析", rl.resolve("36.02") == "36.02" and ros.state.hexes.has("36.02"))
	check("ROS 36.2 与 36.02 同格", rl.resolve("36.2") == "36.02")
	var rostov: String = rl.resolve("Rostov")
	check("ROS 罗斯托夫同格", rostov != "" and rl.resolve("罗斯托夫") == rostov)
	var barrage_sample := "司令，炮击可打击 1 处目标，建议优先压制 9.15（守备估计约 3.5，敌情未明），支援邻近部队进攻。"
	var sample_code := rl.bbcode(barrage_sample)
	check("ROS 守备估计数值 3.5 不成格号链接", sample_code.contains("[url=hex:9.15]9.15[/url]") \
		and not "3.5[/url]" in sample_code and not "hex:3:5" in sample_code)
	check("ROS 数值语境不误链两位小数", not "[url=hex:" in rl.bbcode("守备估计约 9.15，敌情未明。"))
	check("ROS 地名后括号格号", Staff.place_label(ros.state, "8.15") == "Staraya Karan（8.15）" \
		and Staff.place_label(ros.state, "9.15") == "9.15")
	var named := rl.bbcode("建议先压制 Staraya Karan（8.15）。")
	check("ROS 地名与括号格号均可点击", named.contains("[url=hex:8.15]Staraya Karan[/url]") \
		and named.contains("[url=hex:8.15]8.15[/url]"))
	check("ROS 参谋军情使用地名加坐标", Staff.reply({"kind":"guard", "at":"8.15",
		"at_label":"Staraya Karan（8.15）", "empty":true}) == "Staraya Karan（8.15） 仍由我军控制。目前无人驻守，建议派分队警戒。")
	# 参谋指出的单位番号也要能点击定位到该部当前所在格。
	var unit_id := ""
	var unit_name := ""
	for raw_uid in ros.state.unit_state:
		var uid := str(raw_uid)
		if not ros.state.is_on_map(uid):
			continue
		var nm: String = str(ros.state.unit_name(uid))
		if nm.length() >= 4 and nm != uid:
			unit_id = uid
			unit_name = nm
			break
	check("ROS has on-map unit for designation link test", unit_id != "" and unit_name != "")
	if unit_id != "":
		var uh: String = str(ros.state.unit_state[unit_id].hex)
		var unit_text := "建议 %s 向 36.02 推进。" % unit_name
		var unit_code := rl.bbcode(unit_text)
		check("ROS 番号转成单位链接", unit_code.contains("[url=unit:%s]%s[/url]" % [unit_id, unit_name]) \
			and unit_code.contains("]36.02[/url]"))
		check("ROS 番号不误伤更长英文串", not rl.bbcode("X" + unit_name + " 推进").contains("unit:" + unit_id))
		var ros_dock = ros.staff_dock
		ros_dock.response.text = unit_text
		check("ROS 参谋文本含番号链接", "[url=unit:%s]" % unit_id in ros_dock.response._label.text)
		var ros_before: Dictionary = ros.state.unit_state.duplicate(true)
		var ros_rev: int = ros.state.state_revision
		ros_dock.response._clicked("unit:" + unit_id)
		check("点击参谋文本中的番号定位到单位格", ros.board.victory_focus == uh and ros.state.is_on_map(unit_id))
		check("点击番号不改动单位与局面", ros.state.unit_state == ros_before and ros.state.state_revision == ros_rev)
		# 参谋室（咨询窗口）里的番号链接把单位编号交给定位回调。
		var ros_seen := [""]
		var ros_gw = ros._ensure_guide_window()
		var ros_ui := Consult.new()
		ros_gw._body.add_child(ros_ui)
		ros_ui.setup(Service.new(), [{"kind": "guard", "hex": uh, "at": "x", "empty": true}],
			func(): return true, func(uid, hx): ros_seen[0] = uid + "|" + hx, Callable(), ros.state)
		ros_ui._answer.text = "建议 " + unit_name + " 向 36.02 推进。"
		check("参谋室回答含番号链接", "[url=unit:%s]" % unit_id in ros_ui._answer._label.text)
		ros_ui._answer._clicked("unit:" + unit_id)
		check("参谋室点击番号按单位定位", ros_seen[0] == unit_id + "|")
		ros_ui.queue_free()
	await _close(ros)

	# AFB 5.0: A.x.y 与 Desk 风格 A1.2。
	var afb = await _open("autumn-for-barbarossa", "5.0", "axis")
	var al := Links.new()
	al.sync(afb.state)
	var a12: String = al.resolve("A.1.2")
	check("AFB A.1.2 与 A1.2 同格", a12 == "A.1.2" and al.resolve("A1.2") == a12)
	var smol: String = al.resolve("Smolensk")
	check("AFB 斯摩棱斯克同格", smol != "" and al.resolve("斯摩棱斯克") == smol)
	await _close(afb)

	print("Staff location link failures %d" % fails)
	quit(1 if fails > 0 else 0)