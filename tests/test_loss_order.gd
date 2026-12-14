extends SceneTree

## SCS 8.0a / 8.0b / 8.0c：军力损失的派损顺序。
##  8.0a 第一点必须由「最强」承担（攻方比印刷攻击、守方比印刷防御）。
##  8.0b 同一场战斗里，必须所有参战单位各承担一点之后，才允许有人承担第二点。
##  8.0c 在 a/b 之内，拥有者自由分配，可重复指定同一单位；超出承受能力的点数忽略。
## 用同一个 3 枚两血单位堆叠验证：候选集顺序 + 端到端派损结果。
## 运行：godot --headless --path . --script tests/test_loss_order.gd

var fails := 0
const HexGrid = preload("res://scripts/core/hexgrid.gd")


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _sorted(arr: Array) -> Array:
	var out := arr.duplicate()
	out.sort()
	return out


## 三枚两血、印刷防御互不相同的友军单位，按防御从高到低返回。
func _pick_stack(s) -> Array:
	var pool: Array = []
	for uid in s.unit_state:
		if not s.is_alive(uid):
			continue
		if s.unit_steps(uid) < 2:
			continue
		pool.append(str(uid))
	var by_side := {}
	for uid in pool:
		var side: String = str(s.unit_side(uid))
		if not by_side.has(side):
			by_side[side] = []
		(by_side[side] as Array).append(uid)
	for side in by_side:
		var ids: Array = by_side[side]
		ids.sort_custom(func(a, b): return s.printed_defense(a) > s.printed_defense(b))
		var pick: Array = []
		var seen := {}
		for uid in ids:
			var v: int = int(s.printed_defense(uid))
			if seen.has(v):
				continue
			seen[v] = true
			pick.append(uid)
			if pick.size() == 3:
				break
		if pick.size() == 3:
			return pick
	return []


func _run() -> void:
	var s = GameState.new()
	if not s.load_work("it-never-snows", "5.3"):
		print("SKIP  INS 5.3 未载入")
		quit(0)
		return
	var stack := _pick_stack(s)
	if stack.size() < 3:
		print("SKIP  两血单位不足三枚（防御值需互不相同）")
		quit(0)
		return
	var top := str(stack[0])
	var mid := str(stack[1])
	var weak := str(stack[2])
	check("strongest has higher defense", s.printed_defense(top) > s.printed_defense(mid), true)
	check("middle has higher defense", s.printed_defense(mid) > s.printed_defense(weak), true)

	# ---------- 8.0a：没人吃过损失时，候选只有最强 ----------
	var cand0 := s.loss_candidates(stack, "defense", {})
	check("8.0a first point goes to the single strongest", _sorted(cand0), [top])

	# ---------- 8.0b：最强吃过一点后，候选只剩还没吃的两枚 ----------
	var cand1 := s.loss_candidates(stack, "defense", {top: 1})
	check("8.0b second point refuses the strongest", cand1.has(top), false)
	check("8.0b second point offers the rest", _sorted(cand1), _sorted([mid, weak]))

	var cand2 := s.loss_candidates(stack, "defense", {top: 1, mid: 1})
	check("8.0b third point is the last one", _sorted(cand2), [weak])

	# ---------- 8.0c：三人都吃过一点后，才允许再来一轮 ----------
	var cand3 := s.loss_candidates(stack, "defense", {top: 1, mid: 1, weak: 1})
	check("8.0c a fourth point may return to someone", _sorted(cand3), _sorted(stack))

	# ---------- 端到端：3 点 -> 三人各一点，无人被消灭 ----------
	var hx := ""
	for h in s.hexes:
		hx = str(h)
		break
	var placed: Array = []
	for uid in stack:
		s.unit_state[uid]["hex"] = hx
		s.unit_state[uid]["step_loss"] = false
		s.unit_state[uid]["eliminated"] = false
		placed.append(uid)
	s.invalidate_zoc()
	s._loss_on(placed, 3, "defense", [])
	var lost := 0
	for uid in placed:
		if s.is_step_lost(uid):
			lost += 1
	check("8.0b 3 points flip all three units", lost, 3)
	check("8.0b nobody is eliminated by 3 points", placed.any(func(uid): return not s.is_alive(uid)), false)

	# ---------- 端到端：4 点 -> 第二轮回到最强的，两血用尽即消灭 ----------
	var s2 = GameState.new()
	s2.load_work("it-never-snows", "5.3")
	for uid in stack:
		s2.unit_state[uid]["hex"] = hx
		s2.unit_state[uid]["step_loss"] = false
		s2.unit_state[uid]["eliminated"] = false
	s2.invalidate_zoc()
	s2._loss_on(stack, 4, "defense", [])
	check("8.0c fourth point returns to the strongest", s2.is_alive(top), false)
	check("8.0c the other two survive the fourth point", s2.is_alive(mid) and s2.is_alive(weak), true)

	# ---------- 8.0a 优先于 8.0c：玩家硬点弱单位两次，第一点仍归最强 ----------
	var s3 = GameState.new()
	s3.load_work("it-never-snows", "5.3")
	for uid in stack:
		s3.unit_state[uid]["hex"] = hx
		s3.unit_state[uid]["step_loss"] = false
		s3.unit_state[uid]["eliminated"] = false
	s3.invalidate_zoc()
	s3._loss_on(stack, 2, "defense", [weak, weak])
	check("8.0a outranks the player's pick for point one", s3.is_step_lost(top), true)
	check("8.0b the second point still avoids the strongest",
		s3.is_step_lost(mid) or s3.is_step_lost(weak), true)
	check("8.0c an illegal repeat never gives one unit two points",
		int(s3.is_step_lost(mid)) + int(s3.is_step_lost(weak)), 1)

	# ---------- 8.0c：三人各吃一点后，第四点可以再指定同一枚 ----------
	var s5 = GameState.new()
	s5.load_work("it-never-snows", "5.3")
	for uid in stack:
		s5.unit_state[uid]["hex"] = hx
		s5.unit_state[uid]["step_loss"] = false
		s5.unit_state[uid]["eliminated"] = false
	s5.invalidate_zoc()
	s5._loss_on(stack, 4, "defense", [top, mid, weak, top])
	check("8.0c the named unit takes the repeated point", s5.is_alive(top), false)
	check("8.0c repeat leaves the other two one step down",
		s5.is_step_lost(mid) and s5.is_step_lost(weak), true)

	# ---------- 8.0c：超出承受能力的点数忽略不计 ----------
	var s4 = GameState.new()
	s4.load_work("it-never-snows", "5.3")
	var single: Array = [top]
	s4.unit_state[top]["hex"] = hx
	s4.unit_state[top]["step_loss"] = false
	s4.unit_state[top]["eliminated"] = false
	s4.invalidate_zoc()
	s4._loss_on(single, 5, "defense", [])
	check("8.0c excess points are ignored", s4.is_alive(top), false)
	check("8.0c single unit takes exactly its capacity", s4.loss_capacity(top), 0)

	print("LOSS ORDER  %s  fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)