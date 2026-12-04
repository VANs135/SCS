class_name WorkRegistry
extends RefCounted

## Single place that maps a work id to its profile. The core never names a
## concrete work; the shell/catalog picks the id and passes it to GameState.

const ROSTOV_PROFILE = preload("res://scripts/works/rostov/profile.gd")
const INS_PROFILE = preload("res://scripts/works/ins/profile.gd")


static func create(work_id: String) -> WorkProfile:
	match work_id:
		"rostov-41":
			return ROSTOV_PROFILE.new()
		"it-never-snows":
			return INS_PROFILE.new()
	return null


static func ids() -> Array:
	return ["rostov-41", "it-never-snows"]


## The shell's default work; kept here so GameState never names a work id.
static func default_id() -> String:
	return "rostov-41"
