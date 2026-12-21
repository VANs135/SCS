class_name AppSettings
extends RefCounted

## Player-facing shell settings. Saves to user://settings.cfg so the front menu
## and the board shell read one source instead of each keeping its own copy.

const PATH := "user://settings.cfg"
static var settings_path := PATH
const SCALES := [1.0, 1.25, 1.5]

static var fullscreen := false
static var ui_scale := 1.0


static func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(settings_path) != OK:
		return
	fullscreen = bool(cfg.get_value("display", "fullscreen", false))
	var s := float(cfg.get_value("display", "ui_scale", 1.0))
	ui_scale = _nearest_scale(s)


static func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("display", "fullscreen", fullscreen)
	cfg.set_value("display", "ui_scale", ui_scale)
	cfg.save(settings_path)


static func set_fullscreen(value: bool) -> void:
	fullscreen = value
	save_settings()


static func set_ui_scale(value: float) -> void:
	ui_scale = _nearest_scale(value)
	save_settings()


static func reset() -> void:
	fullscreen = false
	ui_scale = 1.0
	save_settings()


static func _nearest_scale(value: float) -> float:
	var best: float = SCALES[0]
	for s in SCALES:
		if absf(float(s) - value) < absf(best - value):
			best = float(s)
	return best


## Applied to the real window, not to a control, so the whole shell (menu and
## board) scales together. Headless runs have no window mode to change.
static func apply(win: Window) -> void:
	if win == null:
		return
	win.content_scale_factor = ui_scale
	if DisplayServer.get_name() == "headless":
		return
	var want := DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen \
		else DisplayServer.WINDOW_MODE_WINDOWED
	if DisplayServer.window_get_mode() != want:
		DisplayServer.window_set_mode(want)
