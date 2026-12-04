extends SceneTree

func _init() -> void:
	var s := GameState.new()
	s.load_all()
	var found := ""
	var target := ""
	for uid in s.unit_state:
		if s.unit_side(uid) != "soviet":
			continue
		var ts := s.overrun_targets_for(uid)
		if not ts.is_empty():
			found = uid
			target = ts[0]
			break
	print("overrun ", found, " ", s.unit_name(found), " -> ", target)
	if found != "":
		print(s.resolve_overrun(found, target))
		print("hex now ", s.unit_state[found]["hex"], " target units ", s.hex_units(target).size())
	quit()
