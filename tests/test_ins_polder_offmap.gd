extends SceneTree

## INS 5.11 / 5.12 的两条剧本例外（原文见 INS_Additional_Scenarios.pdf）：
##  - 首回合落在 Polder 的盟军空降兵可以照常行动，第 2 回合起才受 2.1e 限制；
##  - 5.12 散落出图的单位不放逐，放到出图一侧的地图边缘格。
## 运行：godot --headless --path . --script tests/test_ins_polder_offmap.gd

const HexGridScript = preload("res://scripts/core/hexgrid.gd")
const DIE = {"N": 1, "NE": 2, "SE": 3, "S": 4, "SW": 5, "NW": 6}

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _load(sid: String):
	var s = GameState.new()
	s.load_work("it-never-snows", sid)
	return s


## 找一个某方向没有邻格的边缘格，返回 [hex, dir]。
func _edge_hex(s) -> Array:
	for hx in s.hexes:
		for d in HexGridScript.DIRECTIONS:
			if HexGridScript.neighbor_key(hx, d) == "":
				return [hx, d]
	return []


func _first_dropper(s) -> String:
	var roster: Array = s.airdrop_roster()
	for e in roster:
		if e is Dictionary and s.unit_defs.has(str(e.get("uid", ""))):
			return str(e["uid"])
	if not roster.is_empty():
		var e0 = roster[0]
		if e0 is Dictionary:
			return str(e0.get("uid", ""))
		return str(e0)
	return ""


func _run() -> void:
	var polder := {"terrains": ["Polder"]}
	var clear := {"terrains": ["Clear"]}

	# --- 2.1e 与 5.11/5.12 的首回合豁免
	var s11 = _load("5.11")
	check("5.11 首回合落 Polder 不受限", s11.profile.landing_no_move(polder, 1), false)
	check("5.11 第 2 回合落 Polder 受限", s11.profile.landing_no_move(polder, 2), true)
	check("5.11 非 Polder 不受限", s11.profile.landing_no_move(clear, 2), false)

	var s12 = _load("5.12")
	check("5.12 首回合落 Polder 不受限", s12.profile.landing_no_move(polder, 1), false)
	check("5.12 第 2 回合落 Polder 受限", s12.profile.landing_no_move(polder, 2), true)

	var s10 = _load("5.10")
	check("5.10 没这条例外，首回合就受限", s10.profile.landing_no_move(polder, 1), true)

	# --- 2.1e 真实空投入口在 Polder 落点写入 no_move_turn
	var drop_uid := _first_dropper(_load("5.12"))
	check("5.12 找到可空投单位", drop_uid != "", true)
	if drop_uid != "":
		var s12_t1 = _load("5.12")
		s12_t1.resolve_air_drop(drop_uid, "E_Top.1.22", 1, 0, 6)
		check("5.12 首回合落 Polder 不写 no_move_turn",
			int(s12_t1.unit_state.get(drop_uid, {}).get("no_move_turn", -2)), -1)
		var s12_t2 = _load("5.12")
		s12_t2.turn = 2
		s12_t2.resolve_air_drop(drop_uid, "E_Top.1.22", 1, 0, 6)
		check("5.12 第 2 回合落 Polder 写 no_move_turn",
			int(s12_t2.unit_state.get(drop_uid, {}).get("no_move_turn", -2)), 2)
		check("5.12 第 2 回合落 Polder 移动被拦",
			str(s12_t2.movement_block_reason(drop_uid)), "polder")

	# --- 5.12 散落出图：放回边缘格
	var edge: Array = _edge_hex(s12)
	check("5.12 找到边缘格", edge.size(), 2)
	if edge.size() == 2:
		var dz := str(edge[0])
		var dir := str(edge[1])
		var uid := _first_dropper(s12)
		check("5.12 找到空降单位", uid != "", true)
		if uid != "":
			var res: Dictionary = s12.resolve_air_drop(uid, dz, int(DIE[dir]), 10, 1)
			check("5.12 出图不损失", bool(res.get("destroyed", true)), false)
			check("5.12 标记为边缘回收", bool(res.get("edge_recovered", false)), true)
			var landing := str(res.get("landing", ""))
			check("5.12 落在盘内", s12.hexes.has(landing), true)
			check("5.12 单位还在盘上", str(s12.unit_state.get(uid, {}).get("hex", "")), landing)
			# 边缘格：沿出图方向再走一步就没有格了
			check("5.12 落点就在出图那一侧边缘",
				HexGridScript.neighbor_key(landing, dir), "")

	# --- 5.12 散落撞上离图虚拟格（EXIT.*）：虚拟格不在地图上，应按「出图」处理，
	#     放回出图一侧的地图边缘格，而不是把单位停在虚拟格上。
	var s12b = _load("5.12")
	var sc_exit: Dictionary = s12b.profile.air_drop_scatter_hex(s12b, "E_Top.60.31", 2, 6)
	check("5.12 散落撞出图格：判出图", bool(sc_exit.get("off_map", false)), true)
	check("5.12 散落撞出图格：落在边缘真图格", str(sc_exit.get("landing", "")), "E_Top.62.32")
	var uid3 := "INS-0439"
	var res3: Dictionary = s12b.resolve_air_drop(uid3, "E_Top.60.31", 2, 6, 1)
	check("5.12 撞出图格：标记边缘回收", bool(res3.get("edge_recovered", false)), true)
	check("5.12 撞出图格：不出现在虚拟格", s12b.is_exit_hex(str(res3.get("landing", ""))), false)
	check("5.12 撞出图格：单位在边缘格", str(s12b.unit_state.get(uid3, {}).get("hex", "")), "E_Top.62.32")

	# --- 对照：5.11 没这条例外，出图即损失
	var edge2: Array = _edge_hex(s11)
	if edge2.size() == 2:
		var uid2 := _first_dropper(s11)
		check("5.11 找到空降单位", uid2 != "", true)
		if uid2 != "":
			var res2: Dictionary = s11.resolve_air_drop(uid2, str(edge2[0]),
				int(DIE[str(edge2[1])]), 10, 1)
			check("5.11 出图损失", bool(res2.get("destroyed", false)), true)
			check("5.11 无边缘回收", bool(res2.get("edge_recovered", false)), false)

	print("")
	if fails == 0:
		print("TOTAL PASS (polder / offmap edge)")
	else:
		print("TOTAL FAILS = ", fails)
	quit()
