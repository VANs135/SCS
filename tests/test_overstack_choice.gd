extends SceneTree

## SCS 4.0a：超堆叠要消灭哪几个「由拥有者玩家自行选择」。这里把 limit+1 枚友军
## 放进同一格，指定其中一枚承担，断言被消灭的是它而不是程序自己挑的那个。
## 运行：godot --headless --path . --script tests/test_overstack_choice.gd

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
	var s = GameState.new()
	s.load_work("it-never-snows", "5.3")
	var hx := ""
	for h in s.hexes:
		if s.hex_units(str(h)).is_empty():
			hx = str(h)
			break
	if hx == "":
		print("SKIP  找不到空格")
		quit(0)
		return
	var limit: int = s._stack_limit_at(hx, "allied")
	var ids: Array = []
	for uid in s.unit_state:
		if s.unit_side(uid) != "allied" or not s.is_alive(uid):
			continue
		if s.is_artillery(uid):
			continue
		ids.append(str(uid))
		if ids.size() >= limit + 1:
			break
	if ids.size() < limit + 1:
		print("SKIP  友军单位不足以填满一个超堆叠格")
		quit(0)
		return
	for uid in ids:
		s.unit_state[uid]["hex"] = hx
	s.invalidate_zoc()
	check("4.0a 起始超堆叠", s.stack_count(hx, "allied"), limit + 1)
	var pick := str(ids[ids.size() - 1])
	s.apply_overstack("allied", "phase", [pick])
	check("4.0a 被指定承担的单位被消灭", s.is_alive(pick), false)
	var left := 0
	for uid in ids:
		if s.is_alive(str(uid)):
			left += 1
	check("4.0a 其余单位留在格内", left, limit)
	check("4.0a 消灭后不再超堆叠", s.stack_count(hx, "allied"), limit)

	print("OVERSTACK CHOICE  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
