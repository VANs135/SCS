extends SceneTree

## SCS 12.1 / INS 1.13 / 1.8a：印在图上的「整格桥」（Full Hex Bridge）格子里
## 有一条路从一岸通到另一岸，所以两侧的补给迹线都能沿这条路穿过去——不看
## 桥是谁的，也不看谁最后用过。被爆掉的桥另算（1.11：Bridge Blown 面朝上就
## 不通行），Prepared 面朝上的桥只挡盟军空降师/XXX 军的迹线（1.8a 原文只写
## 在这两段里）。
## 运行：godot --headless --path . --script tests/test_ins_full_bridge_supply.gd

const GameStateScript = preload("res://scripts/core/game_state.gd")

var fails := 0


func check(name: String, got, want) -> void:
	if got == want:
		print("PASS  ", name)
	else:
		fails += 1
		print("FAIL  ", name, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


## 把印刷渡口关掉：补给要过河就只能走桥，免得渡口把结论掩盖了。
func _kill_ferries(s) -> void:
	var p = s.profile
	p._ferries.clear()
	p._ferries_bound = true
	# 渡口是格边缓存的一部分：只清 state 级缓存不够，profile 的 base/edge
	# 缓存里还可能留着“渡口可通”的旧答案。
	p._supply_base_caches.clear()
	p._supply_edge_caches.clear()
	s.get("_supply_cache").clear()


func _run() -> void:
	# 1) 5.6：Arnhem 桥 A.48.5 是整格桥，跨河两侧格边都带 bridge + road
	var s = GameStateScript.new()
	check("5.6 能载入", s.load_work("it-never-snows", "5.6"), true)
	check("A.48.5 地形含 Full Hex Bridge",
		(s.hexes["A.48.5"].get("terrains", []) as Array).has("Full Hex Bridge"), true)
	check("A.48.5 是 full_hex 桥",
		str((s.hexes["A.48.5"].get("bridge_hex", {}) as Dictionary).get("bridge_type", "")), "full_hex")
	check("北岸格边带 bridge+road",
		s.edge_kind("A.49.6", "A.48.5").contains("bridge") and s.edge_kind("A.49.6", "A.48.5").contains("road"), true)
	check("南岸格边带 bridge+road",
		s.edge_kind("A.48.5", "A.47.6").contains("bridge") and s.edge_kind("A.48.5", "A.47.6").contains("road"), true)

	# 2) 双方、双向都能沿这条路走（这就是补给 BFS 用的那个判定）
	check("德军 北岸->桥", s.can_enter_for_zoc("", "A.49.6", "A.48.5", "german", false), true)
	check("德军 桥->南岸", s.can_enter_for_zoc("", "A.48.5", "A.47.6", "german", false), true)
	check("盟军 北岸->桥", s.can_enter_for_zoc("", "A.49.6", "A.48.5", "allied", false), true)
	check("盟军 桥->南岸", s.can_enter_for_zoc("", "A.48.5", "A.47.6", "allied", false), true)
	check("A44.11 铁路整格桥两侧同样通行",
		s.can_enter_for_zoc("", "A.43.11", "A.44.11", "german", false)
			and s.can_enter_for_zoc("", "A.43.11", "A.44.11", "allied", false), true)

	# 3) 只留桥、不留渡口：5.6 南岸照样进德军补给网（南岸只能靠桥过去）
	var s2 = GameStateScript.new()
	s2.load_work("it-never-snows", "5.6")
	_kill_ferries(s2)
	var g2: Dictionary = s2.profile.supply_map_for(s2, "german")
	check("无渡口时 5.6 桥南 A.47.6 有补", g2.has("A.47.6"), true)
	check("无渡口时 5.6 Grabner 的 A.47.5 有补", g2.has("A.47.5"), true)
	check("无渡口时 5.6 4/216 的 A.47.8 有补", g2.has("A.47.8"), true)
	# 敌占格照旧切断：桥面本身进不了补给网（盟军占着）
	check("敌占的桥格 A.48.5 不进德军网", g2.has("A.48.5"), false)

	# 4) 爆桥就断（5.5 的 A44.11 印的是 blown）
	var s3 = GameStateScript.new()
	check("5.5 能载入", s3.load_work("it-never-snows", "5.5"), true)
	check("5.5 A44.11 是 blown", s3.bridge_blocks_move("A.43.11", "A.44.11"), true)
	check("爆桥后德军进不了桥格", s3.can_enter_for_zoc("", "A.43.11", "A.44.11", "german", false), false)
	check("爆桥后盟军进不了桥格", s3.can_enter_for_zoc("", "A.43.11", "A.44.11", "allied", false), false)
	var g3: Dictionary = s3.profile.supply_map_for(s3, "german")
	check("5.5 爆桥格不在德军补给网", g3.has("A.44.11"), false)
	check("5.5 桥西 A.43.11 仍在德军补给网", g3.has("A.43.11"), true)

	# 5) Prepared 面：德军迹线能过（1.8a 的禁令只写给盟军），盟军不能过
	#    （1.8a 两段均写 cannot；勘误 15 再确认“wired bridge 未检查前盟军不能取补”）。
	var s4 = GameStateScript.new()
	check("5.1 能载入", s4.load_work("it-never-snows", "5.1"), true)
	check("5.1 A48.05 是 prepared", s4.prepared_bridge_at_edge("A.48.5", "A.47.6"), true)
	check("Prepared 不妨碍通行（还没爆）", s4.bridge_blocks_move("A.48.5", "A.47.6"), false)
	var g4: Dictionary = s4.profile.supply_map_for(s4, "german")
	check("5.1 德军能跨 Prepared 桥取补", g4.has("A.47.5"), true)
	# 5.1 的空降 DZ 是玩家在盘上摆的；摆一个北岸 DZ，专测空降迹线。
	# 勘误 8 允许空降补给用渡口，所以先把渡口关掉，才能把“过河”限定在桥上。
	_kill_ferries(s4)
	s4.dz_markers.append({"division": "1st British Airborne Division", "kind": "LZ/DZ", "hex": "A.49.6"})
	(s4.get("_supply_cache") as Dictionary).clear()
	var a4: Dictionary = s4.profile._airborne_map(s4)
	check("5.1 空降迹线到得了北岸", a4.has("A.49.6"), true)
	# 南岸还有别的桥/地图通道，不能拿“南岸是否入网”当 Prepared 桥的判据；
	# 直接锁定 A48.05 两条桥跨的补给通行。
	check("盟军补给格边拒绝 Prepared 桥（北跨）",
		s4.profile._supply_edge_passable(s4, "allied", "A.49.6", "A.48.5", {}), false)
	check("盟军补给格边拒绝 Prepared 桥（南跨）",
		s4.profile._supply_edge_passable(s4, "allied", "A.48.5", "A.47.6", {}), false)
	check("德军补给格边允许 Prepared 桥（北跨）",
		s4.profile._supply_edge_passable(s4, "german", "A.49.6", "A.48.5", {}), true)
	check("德军补给格边允许 Prepared 桥（南跨）",
		s4.profile._supply_edge_passable(s4, "german", "A.48.5", "A.47.6", {}), true)


	print("FULL-BRIDGE-SUPPLY fails=", fails)
	quit()
