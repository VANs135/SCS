extends SceneTree

## INS APP9 note (c)：全格桥的战斗位移（Left 2 / Left 1 / Right 1）。
## 地形表 Full Hex Bridge 那行战斗值是 "(c)"，没有固定位移，只能按攻击方构成算。
## 运行：godot --headless --path . --script tests/test_ins_bridge_combat_shift.gd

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
	var s := GameState.new()
	check("ins state loads", s.load_work("it-never-snows", "5.4"), true)

	# 找一个带陆岸邻格的全格桥格（Nijmegen / Arnhem / Maas 都行）。
	var bridge_hex := ""
	var land_nb := ""
	var road_nb := ""
	for hx in s.hexes:
		if not s.is_full_hex_bridge(str(hx)):
			continue
		for nb in s._nb_list.get(hx, []):
			var nbs := str(nb)
			if not s.hexes.has(nbs) or s.is_full_hex_water(nbs):
				continue
			var k := s.edge_kind(str(hx), nbs).to_lower()
			if k.contains("sea") and not k.contains("bridge"):
				continue
			if land_nb == "":
				land_nb = nbs
			if road_nb == "" and (s.hexes.get(str(hx), {}).get("road_nb", []) as Array).has(nbs):
				road_nb = nbs
		bridge_hex = str(hx)
		if land_nb != "" and road_nb != "":
			break
	check("map has a full hex bridge with a land neighbour", bridge_hex != "", true)
	check("that bridge hex has a road exit", road_nb != "", true)

	var ally := ""
	var ally2 := ""
	var german := ""
	for uid in s.unit_state:
		if not s.is_alive(uid):
			continue
		if s.unit_side(uid) == "allied" and not s.is_artillery(uid) \
				and int(s.printed_attack(uid)) > 0:
			if ally == "":
				ally = str(uid)
			elif ally2 == "":
				ally2 = str(uid)
		elif s.unit_side(uid) == "german" and german == "":
			german = str(uid)
	check("found allied attackers", ally != "" and ally2 != "", true)
	check("found a german defender", german != "", true)

	if bridge_hex != "" and land_nb != "" and ally != "" and ally2 != "" and german != "":
		var def_home := str(s.unit_state[german]["hex"])
		var a_home := str(s.unit_state[ally]["hex"])
		var b_home := str(s.unit_state[ally2]["hex"])
		# 1) 攻方全在桥格里打出去 → Left 2
		s.unit_state[german]["hex"] = land_nb
		s.unit_state[ally]["hex"] = bridge_hex
		check("attacking only out of the bridge hex is Left 2",
			s.profile.combat_shift_for(s, [ally], land_nb), -2)
		# 2) 再加一个从守方这一岸陆邻合击的部队 → Left 1
		var shore := ""
		for nb in s._nb_list.get(land_nb, []):
			var nbs := str(nb)
			if nbs == bridge_hex or not s.hexes.has(nbs) or s.is_full_hex_water(nbs):
				continue
			if s.profile._land_adjacent(s, nbs, land_nb):
				shore = nbs
				break
		check("defender has a same-bank neighbour", shore != "", true)
		if shore != "":
			s.unit_state[ally2]["hex"] = shore
			check("bridge + same-bank attackers is Left 1",
				s.profile.combat_shift_for(s, [ally, ally2], land_nb), -1)
		# 3) 守方在桥格里、攻方都不在桥格且沿路打进去 → Right 1
		if road_nb != "":
			s.unit_state[german]["hex"] = bridge_hex
			s.unit_state[ally]["hex"] = road_nb
			check("attacking into the bridge hex along the road is Right 1",
				s.profile.combat_shift_for(s, [ally], bridge_hex), 1)
			s.unit_state[ally2]["hex"] = road_nb
			check("both attackers on the road keep Right 1",
				s.profile.combat_shift_for(s, [ally, ally2], bridge_hex), 1)
			var off_road := ""
			for nb in s._nb_list.get(bridge_hex, []):
				var nbs := str(nb)
				if not s.hexes.has(nbs) or s.is_full_hex_water(nbs):
					continue
				if not (s.hexes.get(bridge_hex, {}).get("road_nb", []) as Array).has(nbs):
					off_road = nbs
					break
			if off_road != "":
				s.unit_state[ally]["hex"] = off_road
				s.unit_state[ally2]["hex"] = off_road
				check("attacking into the bridge hex off the road is no shift",
					s.profile.combat_shift_for(s, [ally, ally2], bridge_hex), 0)
		# 4) 和桥无关的战斗不加位移
		s.unit_state[german]["hex"] = land_nb
		s.unit_state[ally]["hex"] = shore if shore != "" else land_nb
		check("no bridge involvement means no shift",
			s.profile.combat_shift_for(s, [ally], land_nb), 0)
		# 5) 真的进到战斗列里：桥格打出去的总位移 = -2
		s.phase = GameState.Phase.COMBAT
		s.active_side = "allied"
		s.begin_phase()
		s.unit_state[german]["hex"] = land_nb
		s.unit_state[ally]["hex"] = bridge_hex
		var r: Dictionary = s.roll_combat(land_nb, [ally])
		if bool(r.get("ok", false)):
			# 桥位移与守方格地形位移叠加（地形表 Full Hex Bridge 行本身是 "(c)"）。
			check("bridge attack odds take the Left 2",
				int(r.get("shift", 0)), s.defender_shift(land_nb) - 2)
		else:
			print("SKIP  combat wiring: ", r.get("reason", ""))
		s.unit_state[german]["hex"] = def_home
		s.unit_state[ally]["hex"] = a_home
		s.unit_state[ally2]["hex"] = b_home

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)
