extends SceneTree

func _init() -> void:
	var s := GameState.new()
	var ok := s.load_all()
	print("load=", ok)
	print("hexes=", s.hexes.size(), " units=", s.unit_state.size(), " turn=", s.turn, " phase=", s.phase_name())
	print("vp=", s.compute_vp())
	print("log=", s.log_text())
	quit()
