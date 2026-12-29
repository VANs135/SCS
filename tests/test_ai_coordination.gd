extends "res://tests/test_ai_depth.gd"


func _compete() -> void:
	for mode in ["north","south","counter","defend"]:
		var key := "15.16" if mode in ["north","counter"] else "15.20"
		var s := _load("rostov-41","2.1","axis")
		var layout := {"C041":"15.16","C042":"15.14","C134":"15.15","C135":"16.15",
				"C045":"15.20","C047":"15.18","C136":"15.19","C133":"16.19","C028":"12.17"}
		if mode in ["counter","defend"]:
			layout.erase("C135")
			layout["C142"]="16.15"
			layout["C028"]="15.17"
		for u in layout:
			s._place_unit(u,layout[u],false)
		var ai := _ai(s)
		ai.evaluator.ensure()
		ai.line_screen.prepare(s,"axis",ai.planner,ai.evaluator,ai._walk_cached,[])
		ai.field_front.prepare(s,"axis",ai.planner,ai.line_screen,ai.evaluator,[])
		ai.field_front.points[key]=true
		ai.step()
		print("FRONT contest ",mode," ",ai.front_sectors.priorities,ai.front_sectors.orders,ai.line_screen.orders)
		if mode=="counter":
			check("prefer counterattack at defended objective",ai.line_screen.orders.get("C028",{}).get("target")=="16.15" and not ai.front_sectors.orders.has("C028"))
			continue
		var tip := "15.15" if key=="15.16" else "15.19"
		check("guard priority "+key,ai.front_sectors.orders.get("C028",{}).get("tip")==tip)
		check("no double booking",not ai.line_screen.orders.has("C028"))


func _pulls() -> void:
	for col in [21,18]:
		var s := _load("rostov-41","2.1","axis")
		for row in [["15","C041","C042","C137","C138"],[str(col),"C045","C047","C139","C140"]]:
			var mid: String = row[0]+".15"
			var nb: Array = s._nb_list[mid]
			s._place_unit(row[1],mid,false)
			s._place_unit(row[2],row[0]+".12",false)
			s._place_unit(row[3],nb[1],false)
			s._place_unit(row[4],nb[5],false)
		var ai := _ai(s)
		for i in 5:
			if not ai.step().acted:
				break
		print("FRONT pulls ",col,ai.front_sectors.orders,ai.field_front.guards,ai.log_lines)
		var count := ai.front_sectors.orders.values().filter(func(p):return p.role=="fallback").size()
		check("separate lines "+str(col),count==(2 if col==21 else 1))
		check("second position "+str(col),(s.unit_state.C045.hex==str(col)+".15")==(col==18))
		if col==18:
			s.turn+=1
			s.begin_phase()
			ai.begin_half_turn()
			ai.step()
			print("FRONT next wave ",ai.front_sectors.orders,ai.log_lines)
			check("neighbor reconsidered next turn",ai.front_sectors.orders.get("C045",{}).get("role")=="fallback")


func _chain() -> void:
	var s := _load("rostov-41","2.1","axis")
	var layout := {"C041":"15.16","C042":"15.14","C134":"15.15","C142":"16.15","C021":"15.17","C028":"12.13"}
	for u in layout:
		s._place_unit(u,layout[u],false)
	var ai := _ai(s)
	for i in 6:
		if not ai.step().acted:
			break
	check("movement alone does not start pursuit",ai.line_screen.battles.is_empty())
	s.phase=GameState.Phase.COMBAT
	s.begin_phase()
	ai.step()
	check("actual counter recorded",ai.line_screen.battles.get("16.15")==s.turn)
	# 同一场反击的后续局面。让敌军退至另一格，再分别加入支援、重占原格、移除支点。
	s.turn+=1
	for mode in ["clear","reinforced","retaken","no_anchor","expired"]:
		if mode=="expired":
			s.turn+=1
		s.phase=GameState.Phase.MOVEMENT
		s.unit_state.clear()
		s._place_unit("C021","15.18",false)
		s._place_unit("C143","16.16",false)
		if mode!="no_anchor":
			s._place_unit("C041","15.16",false)
		if mode=="reinforced":
			s._place_unit("C137","17.16",false)
		if mode=="retaken":
			s._place_unit("C137","16.15",false)
		s.invalidate_zoc()
		s.begin_phase()
		ai.begin_half_turn()
		ai.step()
		print("FRONT chain ",mode,ai.line_screen.battles,ai.line_screen.followups,ai.log_lines)
		if mode=="clear":
			check("follow-up",ai.line_screen.orders.get("C021",{}).get("origin")=="16.15" and ai.line_screen.committed.get("C021")=="16.16")
			check("keep base",s.unit_state.C041.hex=="15.16")
			s.phase=GameState.Phase.COMBAT
			s.begin_phase()
			ai.step()
			check("follow-up battle",ai._tried.has("combat:16.16") and ai.line_screen.battles.get("16.16")==s.turn)
		else:
			check("call off "+mode,ai.line_screen.followups.is_empty())


func _run() -> void:
	_chain()
	_compete()
	_pulls()
	print("Coordination failures ",failures)
	quit(int(failures>0))
