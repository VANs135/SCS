extends SceneTree

## INS 2.1a 注：The Polish AT Co must land at an Allied DZ/LZ。
## 点名的算子（INS-0670 AT 1Pol，机降）不绑在本旅那枚纯 DZ 上，可以落在任一已标定的
## 盟军 DZ/LZ；其余算子仍只认本指挥部那一枚（2.1a 前半句）。
## 运行：godot --headless --path . --script tests/test_ins_dz_any_allied_zone.gd

var fails := 0


func check(name: String, got, want) -> void:
	if got == want:
		print("PASS  ", name)
	else:
		fails += 1
		print("FAIL  ", name, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.9"
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 6:
		await process_frame
	var st = app.state
	check("5.9 先选自由/历史方案", st.dz_mode, "choice")
	check("选自由方案", st.dz_choose("free"), true)
	var places := {
		"1ABN-DIV": "A.48.22",
		"1ABN-1PARA": "A.44.22",
		"1ABN-4PARA": "A.50.31",
		"POL": "A.39.11",
	}
	for mid in places:
		var r: Dictionary = st.dz_place(str(mid), str(places[mid]))
		check("标定 %s → %s" % [mid, places[mid]], bool(r.get("ok", false)), true)

	# 点名的算子：认任一盟军标记
	check("INS-0670 属于可换落区名单", st.airdrop_any_zone("INS-0670"), true)
	check("INS-0671 不在名单里", st.airdrop_any_zone("INS-0671"), false)
	var opts: Array = st.airdrop_zone_options("INS-0670")
	check("可落 4 枚盟军标记", opts.size(), 4)
	var ids: Array = []
	for m in opts:
		ids.append(str(m.get("id", "")))
	check("含 1ABN-DIV", ids.has("1ABN-DIV"), true)
	check("含 POL", ids.has("POL"), true)
	# 默认落区取第一枚已标定的盟军标记（1ABN-DIV 的滑翔 LZ/DZ），不是它本旅那枚 DZ
	check("默认落区是 1ABN-DIV", str(st.airdrop_zone_options("INS-0670")[0].get("id", "")),
		"1ABN-DIV")
	st.air_points = {"airDrop": 9, "glider": 9}
	check("搬去 POL 后落点是波兰旅 DZ", st.airdrop_select_zone("INS-0670", "POL"), true)
	check("落点跟到 A.39.11", st.airdrop_hex_for("INS-0670"), "A.39.11")
	var can: Dictionary = st.airdrop_can_drop("INS-0670")
	check("可以落", bool(can.get("ok", false)), true)
	check("落区记的是 POL", str(can.get("marker", "")), "POL")
	check("按机降算滑翔点", bool(can.get("glider", false)), true)
	check("换成 4 Para 的 DZ", st.airdrop_select_zone("INS-0670", "1ABN-4PARA"), true)
	check("落点跟到 A.50.31", st.airdrop_hex_for("INS-0670"), "A.50.31")
	check("不存在的标记被拒", st.airdrop_select_zone("INS-0670", "NOPE"), false)
	var at: Dictionary = st.airdrop_marker_at("INS-0670", "A.48.22")
	check("点 1ABN-DIV 的格能认出这枚标记", str(at.get("id", "")), "1ABN-DIV")
	check("空格不是落区", st.airdrop_marker_at("INS-0670", "A.10.10").is_empty(), true)

	# 普通算子仍只认本指挥部那一枚
	var one: Array = st.airdrop_zone_options("INS-0671")
	check("波兰伞兵只有一枚标记", one.size(), 1)
	check("且是波兰旅那枚", str(one[0].get("id", "")), "POL")
	check("命令归属仍解析成 POL", str(st.airdrop_marker_for("INS-0670").get("id", "")), "POL")

	print("INS ANY ALLIED ZONE  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)