extends Button

signal actor_changed

## 替换显示层即可接入 Live2D。按钮、触摸区域和命令确认不依赖角色资源。
const DEFAULT_TEXTURE := preload("res://assets/staff/advisor.jpg")
const TEXTURES := {
	"soviet_nkvd_1941": preload("res://assets/staff/portraits/soviet_nkvd_1941.png"),
	"us_101st_1944": preload("res://assets/staff/portraits/us_101st_1944.png"),
	"us_82nd_1944": preload("res://assets/staff/portraits/us_82nd_1944.png"),
	"uk_airborne_1944": preload("res://assets/staff/portraits/uk_airborne_1944.png"),
	"uk_tanker_1940": preload("res://assets/staff/portraits/uk_tanker_1940.png"),
	"uk_tanker_1944": preload("res://assets/staff/portraits/uk_tanker_1944.png"),
	"uk_infantry_1940": preload("res://assets/staff/portraits/uk_infantry_1940.png"),
	"german_infantry_1941": preload("res://assets/staff/portraits/german_infantry_1941.png"),
	"german_panzer_1941": preload("res://assets/staff/portraits/german_panzer_1941.png"),
	"german_infantry_1944": preload("res://assets/staff/portraits/german_infantry_1944.png"),
	"german_panzer_1944": preload("res://assets/staff/portraits/german_panzer_1944.png"),
	"german_fallschirmjaeger_1940": preload("res://assets/staff/portraits/german_fallschirmjaeger_1940.png"),
}
const LABELS := {
	"soviet_nkvd_1941": "1941 苏军内务部少校",
	"us_101st_1944": "1944 美军101空降师少校",
	"us_82nd_1944": "1944 美军82空降师少校",
	"uk_airborne_1944": "1944 英军空降第一师少校",
	"uk_tanker_1940": "1940 英军装甲兵少校",
	"uk_tanker_1944": "1944 英军装甲兵少校",
	"uk_infantry_1940": "1940 英军步兵少校",
	"german_infantry_1941": "1941 东线德军步兵少校",
	"german_panzer_1941": "1941 东线德军装甲兵少校",
	"german_infantry_1944": "1944 西线德军步兵少校",
	"german_panzer_1944": "1944 西线德军装甲兵少校",
	"german_fallschirmjaeger_1940": "1940 德军空降猎兵少校",
}
const INK := Color("#211d17")
const BRASS := Color("#e7c781")
const TAG_HEIGHT := 15.0
var actor_slot := Control.new()
var portrait_id := ""
var portrait_texture: Texture2D = DEFAULT_TEXTURE
var _speaking := false


## Work / scenario / viewed side -> portrait id. Empty means the fallback advisor
## image is used (unknown work, side or scenario).
static func select_id(work_id: String, scenario_id: String, side: String, seed_value: int = 0) -> String:
	var wid := work_id.strip_edges()
	var sid := scenario_id.strip_edges()
	var sd := side.strip_edges()
	match wid:
		"autumn-for-barbarossa", "rostov-41":
			if sd == "soviet":
				return "soviet_nkvd_1941"
			if sd == "axis":
				return _pick(seed_value, wid, sid, sd,
					["german_infantry_1941", "german_panzer_1941"])
		"fallschirmjaeger":
			if sd == "axis":
				return "german_fallschirmjaeger_1940"
			if sd == "allied":
				# 5.3 含英法增援，其余两个剧本为步兵为主的荷兰守军。
				return "uk_tanker_1940" if sid == "5.3" else "uk_infantry_1940"
		"it-never-snows":
			if sd == "allied":
				return _ins_allied(sid)
			if sd == "german":
				return _ins_german(sid, seed_value)
	return ""


static func _ins_allied(sid: String) -> String:
	match sid:
		"5.5", "5.6", "5.9":
			return "uk_airborne_1944"
		"5.7", "5.10":
			return "us_82nd_1944"
		"5.8", "5.11":
			return "us_101st_1944"
		"5.1", "5.2", "5.3", "5.4", "5.12":
			return "uk_tanker_1944"
	return ""


static func _ins_german(sid: String, seed_value: int) -> String:
	match sid:
		"5.5", "5.6", "5.7", "5.9", "5.10":
			return "german_panzer_1944"
		"5.8", "5.11", "5.12":
			return "german_infantry_1944"
		"5.1", "5.2", "5.3", "5.4":
			return _pick(seed_value, "it-never-snows", sid, "german",
				["german_infantry_1944", "german_panzer_1944"])
	return ""


static func _pick(seed_value: int, work_id: String, scenario_id: String, side: String, options: Array) -> String:
	var h := int(seed_value) ^ work_id.hash() ^ scenario_id.hash() ^ side.hash()
	return str(options[posmod(h, options.size())])


static func label_for(id: String) -> String:
	return str(LABELS.get(id, "参谋"))


static func has_portrait(id: String) -> bool:
	return TEXTURES.has(id)


static func texture_for(id: String) -> Texture2D:
	return TEXTURES.get(id, DEFAULT_TEXTURE)


static func portrait_ids() -> Array:
	return TEXTURES.keys()


static func default_texture() -> Texture2D:
	return DEFAULT_TEXTURE


func _ready() -> void:
	name = "StaffPortrait"
	tooltip_text = "参谋室 · 汇报军情、拟订行军方案"
	focus_mode = Control.FOCUS_NONE
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for key in ["normal", "hover", "pressed", "disabled", "focus"]:
		add_theme_stylebox_override(key, StyleBoxEmpty.new())
	actor_slot.name = "ActorSlot"
	actor_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	actor_slot.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	add_child(actor_slot)
	actor_slot.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(queue_redraw)


func set_portrait(id: String) -> void:
	var next_id := id if has_portrait(id) else ""
	if next_id == portrait_id:
		return
	portrait_id = next_id
	portrait_texture = texture_for(next_id) if next_id != "" else DEFAULT_TEXTURE
	queue_redraw()


func install_actor(actor: Control) -> void:
	for child in actor_slot.get_children():
		actor_slot.remove_child(child)
		child.queue_free()
	if actor != null:
		actor_slot.add_child(actor)
		actor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		actor_slot.move_to_front()
		set_speaking(_speaking)
	actor_changed.emit()
	queue_redraw()


func set_speaking(value: bool) -> void:
	_speaking = value
	for actor in actor_slot.get_children():
		if actor.has_method("set_speaking"):
			actor.call("set_speaking", value)
	queue_redraw()


func _draw() -> void:
	if actor_slot.get_child_count() > 0:
		return
	var edge := Color("#fff0b8") if is_hovered() or _speaking else BRASS
	var area := Rect2(0.0, 0.0, size.x, maxf(1.0, size.y - TAG_HEIGHT))
	if portrait_texture != null:
		var tex_size := portrait_texture.get_size()
		if tex_size.x > 0.0 and tex_size.y > 0.0:
			var ratio := minf(area.size.x / tex_size.x, area.size.y / tex_size.y)
			var draw_size := tex_size * ratio
			var pos := Vector2(
				roundf(area.position.x + (area.size.x - draw_size.x) * 0.5),
				roundf(area.end.y - draw_size.y))
			var tint := Color(1.08, 1.08, 1.08) if is_hovered() or _speaking else Color.WHITE
			draw_texture_rect(portrait_texture, Rect2(pos, draw_size), false, tint)
	var tag := StyleBoxFlat.new()
	tag.bg_color = INK
	tag.border_color = edge
	tag.set_border_width_all(1)
	tag.set_corner_radius_all(4)
	var x := roundf(size.x * 0.5)
	draw_style_box(tag, Rect2(x - 18, size.y - TAG_HEIGHT, 36, TAG_HEIGHT))
	draw_string(get_theme_default_font(),
		Vector2(x - 18, size.y - 4), "参谋", HORIZONTAL_ALIGNMENT_CENTER, 36, 10, edge)