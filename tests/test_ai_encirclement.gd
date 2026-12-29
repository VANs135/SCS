extends "res://tests/test_ai_depth.gd"

const Supply = preload("res://scripts/ai/ai_front_supply.gd")
const CASES := [
	["rostov-41","2.1","axis","15.15",["C041","C042","C021","C028","C142","C143"]],
	["autumn-for-barbarossa","5.0","axis","A.13.20",["C001","C002","C066","C042","C149","C150"]],
	["fallschirmjaeger","5.3","allied","49.15",["C001","C002","C226","C228","C231","C238"]],
	["it-never-snows","5.11","allied","C.25.14",["INS-0422","INS-0428","INS-0661","INS-0662","INS-0098","INS-0099"]]
]


func _layout(row: Array, d: int, mode := "normal") -> void:
	var s := _load(row[0],row[1],row[2])
	var side: String = row[2]
	var a: String = row[3]
	var ids: Array = row[4].duplicate()
	var r := (d+3)%6
	var b: String = s._nb_list[a][d]
	var x: String = s._nb_list[a][r]
	var y: String = s._nb_list[b][d]
	var left: String = s._nb_list[x][r]
	var right: String = s._nb_list[y][d]
	if row[0]=="it-never-snows":
		s.turn=16
		for u in [ids[2],ids[3]]:
			s.released_divisions[s.unit_def(u).division]=true
		s.profile.scenario.supply["allied_sources"]=[x,y,left,right]
	if row[0]=="fallschirmjaeger":
		s.turn=10
		s.set_control(s.profile._places.germanSupply,"axis")
	if mode in ["mask","priority","escape","spare"]:
		ids[4]="C067"
		ids[5]="C068"
	if mode=="base":
		s.profile.entry_areas={"D":{"side":"soviet","hexes":[a]},"A":{"side":"axis","hexes":[left]}}
	if mode=="early":
		s.turn=2
	if mode=="one":
		left="13.16"
	var places := [x,y,left,right,a,b]
	for i in ids.size():
		if i==3 and mode=="short":
			continue
		s._place_unit(ids[i],places[i],false)
	var ai := _ai(s)
	if mode=="scope":
		ai.set_unit_scope([ids[2],ids[3]])
	if mode=="reserved":
		ai.staff_reserved=[ids[3]]
	if mode=="cancel":
		ai.defer_moves=true
	if mode=="priority":
		# 把相同弱敌所在格设为剧本得分目标，移动后的重新评估也应保留它。
		s.scenario.victory.locations.append({"name":"test objective","hexes":[a],"vp":6})
		s.set_control(a,s.other_side(side))
	var enemy := s.other_side(side)
	var before := Supply.supplied(s,enemy,ids[4])
	ai.step()
	if mode=="cancel":
		check("first wing pending",ai.ring.mode=="closing" and not ai.pending_move.is_empty())
		ai.pending_move.clear()
		ai.step()
		check("cancel prevents false closure",ai.ring.mode=="" and ai.ring.orders.is_empty() and Supply.supplied(s,enemy,ids[4]))
	elif mode in ["scope","reserved","short","base","early"]:
		check(mode+" no ring",ai.ring.orders.is_empty() and ai.ring.mode=="")
	else:
		if mode!="one":
			check(row[0]+" first wing alone",ai.ring.mode=="closing" and Supply.supplied(s,enemy,ids[4]))
			ai.step()
		var weak := mode in ["mask","escape","spare"]
		var jobs := ai.ring.orders
		check(row[0]+" "+mode+" allocation",jobs.size()==(1 if mode=="one" else 2))
		check(row[0]+" "+mode+" decision",ai.ring.mode==("contain" if weak else "reduce"))
		check(row[0]+" actual cutoff",before and not Supply.supplied(s,enemy,ids[4]) and not Supply.supplied(s,enemy,ids[5]))
		check(row[0]+" no early settlement",not s.is_oos(ids[4]) and not s.is_oos(ids[5]))
		check(row[0]+" both posts",s.unit_state[ids[0]].hex==x and s.unit_state[ids[1]].hex==y)
		for v in jobs:
			check(row[0]+" supplied and arrived "+v,Supply.supplied(s,side,v) and s.unit_state[v].hex==jobs[v].hex and s.stack_count(jobs[v].hex,side)==1)
		if jobs.size()==2:
			check(row[0]+" two wings",HexGrid.distance(jobs.values()[0].hex,jobs.values()[1].hex)>=3)
		print("RING ",row[0]," ",mode," ",ai.ring.snapshot(),ai.log_lines)
		if mode=="escape":
			s.unit_state[ids[2]].hex=left
			s.invalidate_zoc()
		if mode=="spare":
			s._place_unit("C045",x,false)
			s._place_unit("C029",x,false)
			s.invalidate_zoc()
		s.phase=GameState.Phase.COMBAT
		s.begin_phase()
		ai.step()
		print("RING combat ",mode," ",ai.ring.mode,ai.ring.guards,ai.log_lines)
		if mode=="escape":
			check("lost wing reopens pocket",ai.ring.mode=="" and Supply.supplied(s,enemy,ids[4]))
		elif weak:
			check("avoid irrelevant battle",ai.ring.mode=="contain" and not ai._tried.has("combat:"+a) and not ai._tried.has("combat:"+b))
			if mode=="spare":
				check("spare armor released",not ai.ring.guards.has("C029"))
				s.turn+=1
				s.phase=GameState.Phase.MOVEMENT
				s.begin_phase()
				ai.begin_half_turn()
				for i in 8:
					if not ai.step().acted:
						break
				print("SPARE ",s.unit_state.C029.hex,ai.log_lines,ai.ring.snapshot())
				check("armor moves on",s.unit_state.C029.hex!=x and not ai.ring.guards.has("C029"))
				check("still under observation",ai.ring.mode=="contain" and not Supply.supplied(s,enemy,ids[4]))
		elif mode=="normal":
			check("reduce with favorable odds",ai._tried.has("combat:"+a) or ai._tried.has("combat:"+b))
	s.airdrop_mod=null
	s.bridges_mod=null


func _run() -> void:
	for row in CASES:
		_layout(row,0)
	_layout(CASES[2],0,"early")
	for mode in ["one","short","base","reserved","scope","cancel","mask","priority","escape","spare"]:
		_layout(CASES[0],0,mode)
	print("Encirclement failures ",failures)
	quit(int(failures>0))
