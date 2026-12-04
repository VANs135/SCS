extends SceneTree

func _init() -> void:
	var s := GameState.new()
	s.load_all()
	print("start ", s.side_name(s.active_side), " ", s.phase_name())
	var guard := 0
	while s.active_side == "soviet" and guard < 20:
		s.end_phase()
		guard += 1
	print("axis start ", s.side_name(s.active_side), " ", s.phase_name(), " turn ", s.turn)
	guard = 0
	while s.active_side == "axis" and guard < 20:
		s.end_phase()
		guard += 1
	print("next ", s.side_name(s.active_side), " ", s.phase_name(), " turn ", s.turn, " over ", s.game_over)
	print("log tail\n", "\n".join(s.log_lines.slice(maxi(0, s.log_lines.size() - 14))))
	quit()
