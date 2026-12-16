extends SceneTree

## 1.10a / 3.1：炮击与空袭的 Kill Roll 落在同格多单位时，由玩家点选谁吃这一步；
## 3.1 的 75/88 炮由射击方选（chooser=firing）。这一段验核心挂起/落定接口，
## 以及盘面点选前后的状态。
## 运行：godot --headless --path . --script tests/test_step_loss_choice.gd

var fails := 0


class FakeProfile:
	func side_ids() -> Array:
		return ["soviet"]
	func barrage_phases(_side: String) -> Array:
		return ["barrage"]
	func barrage_max_per_target() -> int:
		return 999
	func artillery_cap(_side: String, _weather: String, _roll: int) -> int:
		return 99
	func artillery_cap_roll_needed(_side: String, _weather: String) -> bool:
		return false
	func barrage_requires_spotter(_side: String) -> bool:
		return false
	func barrage_declaration_required() -> bool:
		return true
	func barrage_result(_unit: Dictionary, rating: int, roll: int, mod: int) -> Dictionary:
		return {"modified": roll + mod, "dg": roll <= rating, "step": false}
	func barrage_kill_rule(_unit: Dictionary) -> Dictionary:
		return {"success": [4, 5, 6], "chooser": "target"}
	func barrage_can_eliminate_last_step() -> bool:
		return true
	func air_strike_limit(_side: String, _weather: String) -> int:
		return 0
	func air_strike_phases(_side: String) -> Array:
		return []
	func air_strike_rating(_side: String) -> int:
		return 0
	func air_strike_result(_side: String, rating: int, roll: int, mod: int) -> Dictionary:
		return {"modified": roll + mod, "dg": false, "step": false}
	func air_strike_kill_rule(_side: String) -> Dictionary:
		return {}


class FakeState:
	var profile = FakeProfile.new()
	var turn := 1
	var weather := "clear"
	var unit_state := {
		"a": {"hex": "1.02"},
		"b": {"hex": "1.02"},
	}
	var rng_roll := 5
	func roll_d6() -> int:
		return rng_roll
	func hex_units(hx: String) -> Array:
		var out: Array = []
		for uid in unit_state:
			if str(unit_state[uid].get("hex", "")) == hx \
					and not bool(unit_state[uid].get("eliminated", false)):
				out.append(uid)
		return out
	func unit_steps(uid: String) -> int:
		return 2 if uid in ["a", "b"] else 1
	func printed_defense(_uid: String) -> int:
		return 5
	func is_alive(uid: String) -> bool:
		return unit_state.has(uid) and not bool(unit_state[uid].get("eliminated", false))
	func unit_name(uid: String) -> String:
		return str(uid)
	func eliminate_unit(uid: String) -> void:
		unit_state[uid]["eliminated"] = true
	func log_event(_text: String) -> void:
		pass


func check(label: String, got, want) -> void:
	if str(got) == str(want):
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	var fake := FakeState.new()
	var wb := WorkBarrageSystem.new()

	# ---- 多候选：挂起，不替玩家选 ---------------------------------------
	var r := wb.begin_step_loss(fake, "1.02", "target", "炮击", true)
	var pending: Dictionary = r.get("pending", {})
	check("two candidates suspend the loss", not pending.is_empty(), true)
	check("no unit auto-chosen", str(r.get("unit", "")), "")
	check("pending keeps both candidates", (pending.get("candidates", []) as Array).size(), 2)
	check("pending keeps the chooser", str(pending.get("chooser", "")), "target")
	check("nothing lost yet", bool(fake.unit_state["a"].get("step_loss", false)), false)

	# ---- 玩家点第二枚：只有它吃这一步 -----------------------------------
	var applied := wb.finish_step_loss(fake, pending, "b")
	check("chosen unit takes the step", applied, "b")
	check("chosen unit marked lost step", bool(fake.unit_state["b"].get("step_loss", false)), true)
	check("other unit untouched", bool(fake.unit_state["a"].get("step_loss", false)), false)
	check("a second pick is rejected", wb.finish_step_loss(fake, pending, "a"), "")

	# ---- 单候选：直接落定，不用玩家点 -----------------------------------
	fake.unit_state["b"]["eliminated"] = true
	var single := wb.begin_step_loss(fake, "1.02", "target", "炮击", true)
	check("single candidate resolves directly", str(single.get("unit", "")), "a")

	# ---- 3.1 的 75/88：chooser=firing 原样挂起 ---------------------------
	var gun_rule := {"success": [5, 6], "chooser": "firing"}
	var kill := wb._resolve_kill(fake, "1.02", gun_rule, "炮击")
	check("single target still auto-resolves", str(kill.get("unit", "")), "a")

	fake.unit_state["a"] = {"hex": "1.02"}
	fake.unit_state["b"] = {"hex": "1.02"}
	fake.unit_state["a"]["step_loss"] = false
	fake.unit_state["b"]["step_loss"] = false
	var kill2 := wb._resolve_kill(fake, "1.02", gun_rule, "炮击", "axis")
	var choice2: Dictionary = kill2.get("choice", {})
	check("multi-target kill suspends", not choice2.is_empty(), true)
	check("75/88 keeps firing chooser", str(choice2.get("chooser", "")), "firing")
	# ROS 1.6b：德军可打断苏军阶段放空袭，pending 必须记住真正的开火方。
	check("firing chooser keeps the firing side", str(choice2.get("side", "")), "axis")

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)
