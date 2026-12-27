extends SceneTree

## su_S1_T6 的局部阵地。按战报落点近似编组，不推断未记名堆叠和原骰序列。
const CITY := ["45.08","45.09","46.08","46.09","47.09"]

# 对照组保留现有部署、防线、反击与战斗评分，只停用主攻协调。
class BaselineAttack extends "res://scripts/ai/ai_objective_attack.gd":
	func prepare(_s: GameState, _side: String, _planner, _held: Array) -> void:
		reset()

var failures := 0

func check(label: String, ok: bool) -> void:
	print("PASS " if ok else "FAIL ",label)
	failures+=int(not ok)


func _init() -> void:
	call_deferred("_run")


func _load() -> GameState:
	var s := GameState.new()
	check("load 2.1",s.load_work("rostov-41","2.1",7581339915413253447))
	s.active_side="axis"
	s.setup_active=false
	s.reinforcement_hold_pending=false
	s.due_reinforcements.clear()
	s.unit_state.clear()
	s.turn=4
	s.weather="mud"
	s.phase=GameState.Phase.MOVEMENT
	var groups := {
		"44.07":["C001","C011","C013"],"44.08":["C006","C007","C005"],"44.09":["C023"],
		"45.09":["C033","C021"],"45.10":["C004","C026"],"46.10":["C029","C032"],
		"43.09":["C017"],"44.11":["C016"],"45.11":["C019"],
		"45.08":["C134","C160"],"46.08":["C162","C138"],"46.09":["C159","C135","C144"],
		"47.09":["C115","C070","C108"]}
	for h in groups:
		for u in groups[h]:
			s._place_unit(u,h,u in ["C004","C135"])
		s.set_control(h,s.unit_side(groups[h][0]))
	s.invalidate_zoc()
	s.begin_phase()
	return s


func _brain(s: GameState) -> TacticalAI:
	var ai := TacticalAI.new("ace")
	ai.setup(s,"axis")
	ai.begin_half_turn()
	ai.defer_moves=false
	ai.evaluator.ensure()
	return ai


func _run() -> void:
	if "--compare" in OS.get_cmdline_user_args():
		for n in 8:
			print("LINE sample ",n," before ",_sample(n,false)," after ",_sample(n,true))
		quit(int(failures>0))
		return
	var s := _load()
	var ai := _brain(s)
	var h := "46.09"
	ai.objective_attack.prepare(s,"axis",ai.planner,[])
	ai._build_plan()
	check("one attack and fire objective",ai.objective_attack.focus==h and ai._plan[0].hx==h)
	var top := s.visible_defenders(h,"axis")
	var estimate := ai.objective_attack.defense(s,"axis",h)
	check("weak top and stronger alternative",top==["C144"] and estimate>s.estimated_defense(h))
	s.unit_state["C159"].step_loss=true
	check("unseen step not consulted",is_equal_approx(estimate,ai.objective_attack.defense(s,"axis",h)))
	s.unit_state["C159"].step_loss=false
	var before := s.forecast_combat(h,s.attackers_for(h,"axis"))
	for i in 25:
		if not ai.step().acted:
			break

	var ids := s.attackers_for(h,"axis")
	var after := s.forecast_combat(h,ids)
	print("LINE approach ",ai.log_lines," force ",before.attack," -> ",after.attack)
	check("add strength at breach",after.attack>before.attack and "C021" in ids)
	check("retain foothold",s.unit_state["C021"].hex=="45.09" and s.control_of("45.09")=="axis")
	check("more than one approach",ids.any(func(u):return s.unit_state[u].hex=="47.10"))
	check("trace and stack room",ids.all(func(u):return s.supply_map("axis").has(s.unit_state[u].hex) and s.stack_count(s.unit_state[u].hex,"axis")<=3))
	s.phase=GameState.Phase.COMBAT
	s.begin_phase()
	ai.evaluator.invalidate()
	ai.objective_attack.prepare(s,"axis",ai.planner,[])
	var partial := ids.filter(func(u):return s.unit_state[u].hex!="47.10")
	check("no optimistic frontal attack",ai.objective_attack.risky(s,"axis",h,s.forecast_combat(h,partial),partial))
	check("prepared converging attack remains possible",ai.combat_choice().get("h")==h)
	# 两种压制结果分别验证，不固定战斗掷骰。
	for u in s.hex_units_side(h,"soviet"):
		s.unit_state[u].dg=true
	s.invalidate_zoc()
	ai.evaluator.invalidate()
	ai.objective_attack.prepare(s,"axis",ai.planner,[])
	var choice:=ai.combat_choice()
	check("exploit successful suppression",choice.get("h")==h)
	var step := ai.step()
	print("LINE combat ",ai.log_lines,s.log_lines.slice(-4))
	check("actually attack",step.acted and ai.counts.combat==1 and s.defended_hexes.has(h))
	_fire()
	_single()
	_opening()
	print("Objective failures ",failures)
	quit(int(failures>0))


func _fire() -> void:
	var s := _load()
	s.phase=GameState.Phase.PRE_BARRAGE
	s.barrage.begin_turn(s)
	s.begin_phase()
	var ai:=_brain(s)
	ai.step()
	print("LINE shell ",ai.log_lines,s.log_lines.slice(-3))
	check("actual gun covers main effort",ai.log_lines.has("炮击 46.09"))
	for phase in [GameState.Phase.PRE_BARRAGE,GameState.Phase.MOVEMENT,GameState.Phase.BARRAGE,GameState.Phase.COMBAT]:
		if s.phase!=phase:
			s.phase=phase
			s.begin_phase()
		for i in 32:
			if not ai.step().acted:
				break
	print("LINE joint ",ai.log_lines,s.log_lines.slice(-8))
	check("fire followed by combat",s.defended_hexes.has("46.09") and ai.counts.combat>=1)
	check("retain old sector after advance",not s.hex_units_side("45.09","axis").is_empty())


func _single() -> void:
	var s := _load()
	s.unit_state.erase("C159")
	s.unit_state.erase("C135")
	s.invalidate_zoc()
	var ai:=_brain(s)
	check("single counter defense known",ai.objective_attack.defense(s,"axis","46.09")==s.estimated_defense("46.09"))
	ai.set_unit_scope(["C021"])
	ai.step()
	check("player direction prevails",ai.objective_attack.focus=="")


func _opening() -> void:
	var s := _load()
	for h in CITY:
		for u in s.hex_units_side(h,"soviet"):
			s.unit_state.erase(u)
	s.invalidate_zoc()
	var ai := _brain(s)
	for i in 26:
		if not ai.step().acted:
			break
	var gained := CITY.filter(func(h):return s.control_of(h)=="axis")
	print("LINE expand ",gained,ai.log_lines)
	check("occupy vacated city blocks",gained.size()==CITY.size() and not s.hex_units_side("45.09","axis").is_empty())


## 相同的局部编组和三轮泥泞。苏军保留规则产生的退却、损失和清理，不主动移动、反击或补兵。
func _sample(offset: int, enabled: bool) -> Array:
	var s := _load()
	var ai:=_brain(s)
	if not enabled:
		ai.objective_attack=BaselineAttack.new()
	var history := []
	for t in range(4,7):
		s.turn=t
		s.rng.seed=7581339915413253447+offset+100*(t-4)
		s.barrage.begin_turn(s)
		ai.begin_half_turn()
		var remaining := 0
		for u in s.unit_state:
			if s.unit_side(u)=="axis" and s.is_on_map(u):
				remaining+=s.loss_capacity(u)
		for phase in [GameState.Phase.PRE_BARRAGE,GameState.Phase.MOVEMENT,GameState.Phase.BARRAGE,GameState.Phase.COMBAT]:
			s.phase=phase
			s.begin_phase()
			for i in 32:
				if not ai.step().acted:
					break
		var captured := CITY.filter(func(h):return s.control_of(h)=="axis").size()
		for u in s.unit_state:
			if s.unit_side(u)=="axis" and s.is_on_map(u):
				remaining-=s.loss_capacity(u)
		if enabled and "--detail" in OS.get_cmdline_user_args():
			print("LINE turn ",offset,"/",t,ai.log_lines)
			for h in CITY:
				if s.enemy_units_at(h,"axis").is_empty():
					continue
				var ids := []
				for n in s._nb_list[h]:
					for u in s.hex_units_side(n,"axis"):
						if s.can_attack_from(u,h):
							ids.append(u)
				var p:=s.forecast_combat(h,ids)
				if not p.is_empty():
					print("LINE ",h," atk ",p.attack," est ",p.defense," safe ",ai.objective_attack.defense(s,"axis",h)," col ",ai.objective_attack.column(s,"axis",h,p))
		history.append([captured,ai.counts.combat,remaining])
		s.compute_supply("axis")
		s.cleanup("axis")
		s.cleanup("soviet")
	return history
