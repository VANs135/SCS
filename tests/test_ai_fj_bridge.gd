extends SceneTree

var failures := 0

func check(label: String, ok: bool) -> void:
	print("PASS " if ok else "FAIL ",label)
	if not ok:
		failures += 1


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	for mode in ["bank","cross","short","scope","defer"]:
		_case(mode)
	_attack()
	quit(int(failures>0))


func _attack() -> void:
	var s := GameState.new()
	check("attack loads",s.load_work("fallschirmjaeger","5.1",1940))
	s.setup_active=false
	s.active_side="allied"
	s.turn=3
	s.phase=GameState.Phase.COMBAT
	s.reinforcement_hold_pending=false
	s.unit_state.clear()
	s.vp_ledger.bridgeControl={"13.19|14.19":"axis","5.26|6.25|7.25":"axis","5.27|6.26|7.26":"axis"}
	s._place_unit("C095","13.18",false)
	s._place_unit("C231","13.19",false)
	s._place_unit("C233","14.19",false)
	s.invalidate_zoc()
	var core:=TacticalAI.new("ace")
	core.setup(s,"allied")
	core.begin_half_turn()
	core.defer_moves=true
	var odds: Dictionary = core.evaluator.combat_expected("13.19",["C095"])
	check("unfavorable but advance possible",odds.ev<0.0 and odds.advance_chance>0.0)
	core.step()
	check("last chance",core.counts.combat==1 and core._tried.has("combat:13.19"))
	check("no effect from unrelated attack",not core.fj_bridge.decisive(s,"13.17",["C095"]))


func _case(mode: String) -> void:
	var s := GameState.new()
	check(mode+" loads",s.load_work("fallschirmjaeger","5.1",1940))
	s.setup_active=false
	s.active_side="allied"
	s.turn=3
	s.phase=GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending=false
	s.unit_state.clear()
	var controls := {}
	for p in s.profile.ai_victory(s,"allied").paths:
		if p.kind=="bridge":
			controls["|".join(p.route)]="axis"
	s.vp_ledger.bridgeControl=controls
	var bank := mode in ["bank","scope","defer"]
	var u := "C095" if bank else "C006"
	s._place_unit(u,"13.18" if bank else "5.26",false)
	if bank:
		s._place_unit("C231","14.19",false)
	s.invalidate_zoc()
	check(mode+" all four lost",s.profile.compute_vp(s).bridges==4)
	var core:=TacticalAI.new("ace")
	core.setup(s,"allied")
	core.begin_half_turn()
	core.defer_moves=mode=="defer"
	if mode=="scope":
		core.set_unit_scope([u])
	if mode=="short":
		check("one span is insufficient",not core.fj_bridge._crosses(s,u,["5.26","6.25"],["5.26","6.25","7.25"]))
		s.vp_ledger.bridgeApproaches={u:{"5.26|6.25|7.25":0}}
		check("finish previous crossing",core.fj_bridge._crosses(s,u,["6.25","7.25"],["5.26","6.25","7.25"]))
		check("turning back is insufficient",not core.fj_bridge._crosses(s,u,["6.25","5.26"],["5.26","6.25","7.25"]))
		check("detour does not count",not core.fj_bridge._crosses(s,u,["5.26","5.27","6.26","7.26","7.25"],["5.26","6.25","7.25"]))
		return
	core.step()
	if mode=="scope":
		check("no override",core.fj_bridge.routes.is_empty())
		return
	if mode=="defer":
		check("animation pending",core.pending_move.get("to")=="13.19" and s.unit_state[u].hex=="13.18")
		return
	check(mode+" denies all bridges",s.profile.compute_vp(s).bridges<4)
	if bank:
		check("opposite banks",s.unit_state[u].hex=="13.19" and controls["13.19|14.19"]=="axis")
		core.step()
		check("guard stays",u in core.fj_bridge.guards and s.unit_state[u].hex=="13.19")
		s.phase=GameState.Phase.COMBAT
		check("protect result",not core.step().acted and s.profile.compute_vp(s).bridges==2)
	else:
		check("cross to end",s.unit_state[u].hex=="7.25" and controls["5.26|6.25|7.25"]=="allied")
