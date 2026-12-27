extends SceneTree

const Campaign = preload("res://scripts/ai/staff_campaign.gd")
const Assault = preload("res://scripts/ai/ins_assault.gd")
var failures := 0

func check(label: String, ok: bool) -> void:
	print("PASS " if ok else "FAIL ",label)
	if not ok:
		failures += 1


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var s := GameState.new()
	s.load_work("it-never-snows","5.9",7576773148504811735)
	s.setup_active = false
	s.dz_active = false
	s.active_side = "allied"
	s.phase = GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending = false
	s.unit_state.clear()
	# INS_arnhem 首轮北桥头和相邻格。其余单位是独立的对照局面。
	s._place_unit("INS-0653","A.49.6",false)
	s._place_unit("INS-0628","A.49.6",false)
	s._place_unit("INS-0616","A.49.5",false)
	s._place_unit("INS-0324","A.49.4",false)
	s.invalidate_zoc()
	var c := Campaign.new()
	var plan := c.parse(s,"第1空降师固守安恒桥")
	check("bridge north only",plan.directives["1abn"].tasks[0].points==["A.49.6"])
	c.install(s,plan)
	c.refresh(s)
	var detail := c._own.keys().filter(func(u):return c.task(u).get("sector","")=="bridge_guard")
	check("bridge adjacent support",detail.size()==2 and "INS-0616" in detail)
	check("bridge defensive fire",c.weight(s,"A.49.4",c._own.keys())>0)
	check("bridge garrison stays",detail.all(func(u):return Campaign.target(s,u,c.task(u),{"A.49.6":2})==s.unit_state[u].hex))
	c.clear()
	s.unit_state.clear()
	s._place_unit("INS-0038","A.56.4",false)
	s._place_unit("INS-0324","A.57.7",false)
	var ids := ["INS-0640","INS-0641","INS-0642","INS-0643"]
	for i in ids.size():
		s._place_unit(ids[i],["A.55.4","A.55.5","A.56.5","A.56.6"][i],false)
	s.invalidate_zoc()
	s.begin_phase()
	var request := "第1空降师寻找薄弱地段，集中兵力实施突破"
	var breach := c.parse(s,request)
	check("breach no invented target",breach.has("directives") and breach.directives["1abn"].tasks[0].breach)
	check("breach model cannot dilute",c.model_plans(s,request,["第1空降师扫清当面之敌"]).is_empty())
	c.install(s,breach)
	c.refresh(s)
	check("breach concentrates",ids.all(func(u):return c.task(u).get("line",[])==["A.56.4"]))
	check("breach fire preference",c.weight(s,"A.56.4",ids)>c.weight(s,"A.57.7",ids))
	var core := TacticalAI.new()
	core.setup(s,"allied")
	core.staff_campaign = c
	core.set_unit_scope(ids)
	core.begin_half_turn()
	for i in 10:
		if not core.step().get("acted",false):
			break
		c.refresh(s)
	check("breach no overstack",s.overstack_owner_picks("allied").is_empty())
	s.phase = GameState.Phase.COMBAT
	s.begin_phase()
	c.refresh(s)
	core.begin_half_turn()
	var attack := core.combat_choice()
	check("breach actual assault choice",attack.get("h","")=="A.56.4" and attack.ids.size()>=2)
	s.unit_state.erase("INS-0038")
	s.invalidate_zoc()
	c.refresh(s)
	check("breach stops after gap",c.orders.is_empty())
	s.airdrop_mod = null
	s.bridges_mod = null
	quit(int(failures>0))
