extends SceneTree

## SCS 1.8 series layer (通规集) checks.
##
## The series file is the authority for common constants. It must not grow
## work special rules (barrage, air, DG, stacking, weather, VP).

const SeriesRulesScript = preload("res://scripts/core/series_rules.gd")

var fails := 0


func check(label: String, got, want) -> void:
	var ok := false
	if got is Array and want is Array:
		if got.size() == want.size():
			ok = true
			for i in range(got.size()):
				if str(got[i]) != str(want[i]):
					ok = false
					break
	else:
		ok = str(got) == str(want)
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	var s = SeriesRulesScript.new()
	check("series loads", s.load_all(), true)
	check("series version", s.version(), "1.8")
	# 生效值只由 compile() 落地；这里不带覆盖，等价于纯通规集。
	check("series compiles", s.compile([]), true)
	check("zoc mp cost", s.zoc_mp_cost(), 2.0)
	check("overrun mp cost", s.overrun_mp_cost(), 2.0)
	check("overrun target terrain cap", s.overrun_max_target_terrain_mp(), 2.0)
	check("rounding mode", s.rounding(), "half_up")
	check("standard phases", s.standard_phases(), [
		"movement", "combat", "exploitation", "supply",
	])
	check("zoc attack floor", s.zoc_requires_printed_attack(), 1)
	check("zoc blocks supply", s.zoc_blocks_supply(), true)
	check("zoc retreat loss", s.retreat_loss_per_zoc_hex(), 1)
	check("retreat unfinished hex loss", s.retreat_loss_per_unfinished_hex(), 1)
	check("overrun ZOC ban", s.overrun_prohibited_from_zoc(), true)
	# 7.1 的战果写法（A/D/r/d）是解析语法，不是可覆盖的数值，登记表不再收这一项。
	check("series has no resultKinds registry", s.registry().has("resultKinds"), false)
	check("series has no DG effect", s.data.get("effects", {}).has("dg"), false)
	check("series has no stacking default", s.data.has("stacking_default"), false)
	# §12.2 把断补效果交给作品：通规集不登记，没作品覆盖时是“无效果”的中性值。
	check("series has no OOS registry", s.registry().has("effects.oos.attack"), false)
	check("neutral OOS attack", s.oos_attack_multiplier(), 1.0)
	check("neutral OOS defense", s.oos_defense_multiplier(), 1.0)
	check("neutral OOS movement", s.oos_movement_multiplier(), 1.0)
	check("neutral OOS barrage", s.oos_barrage_allowed(), true)
	check("neutral OOS ZOC", s.oos_has_zoc(), true)
	check("neutral OOS exploit", s.oos_can_exploit(), true)
	check("half-up 1.5", s.round_ratio(1.5), 2)
	check("half-up 2.5", s.round_ratio(2.5), 3)

	var state := GameState.new()
	check("game state owns series", state.series != null, true)
	check("game state series version", state.series.version(), "1.8")
	check("load all", state.load_all(), true)
	check("loaded work", state.profile.work_id, "rostov-41")
	check("loaded series still 1.8", state.series.version(), "1.8")
	# ROS-1.5 的断补值是作品层覆盖，编译后出处应落 work。
	check("rostov OOS attack stays 0.5", state.series.value_of("effects.oos.attack"), 0.5)
	check("rostov OOS attack origin is work",
		str(state.series.origin("effects.oos.attack").get("layer", "")), "work")
	check("rostov OOS barrage off", state.series.oos_barrage_allowed(), false)

	if fails == 0:
		print("ALL SCS 1.8 SERIES TESTS PASS")
		quit(0)
	else:
		print("FAILURES: ", fails)
		quit(1)
