class_name BoardView
extends Control

signal hex_clicked(hex_key: String)
signal hex_double_clicked(hex_key: String)
signal hex_long_pressed(hex_key: String)

var state
var map_texture: Texture2D
var counter_textures: Dictionary = {}

var selected_hex: String = ""
var selected_unit: String = ""
var selected_units: Array = []
var target_hex: String = ""
var selection_color := Color(1.0, 0.82, 0.25)
var highlights: Dictionary = {}  # hex -> Color
var mode: String = "normal"

## Player-switchable overlays pushed by the shell. Both control areas are shown
## at once: `overlay_zoc` is the first side, `overlay_zoc_alt` the second, drawn
## slightly inset so a hex held by both sides shows one wash inside the other.
var overlay_zoc: Dictionary = {}
var overlay_zoc_alt: Dictionary = {}
var overlay_supply: Dictionary = {}
var show_vp: bool = true

var zoom: float = 3.2
var view_center := Vector2(2805.0, 1815.0)
var _fit_scale: float = 0.1
var _drag_start := Vector2.ZERO
var _drag_last := Vector2.ZERO
var _dragging := false
var _moved := false
var _press_time := 0.0
var _suppress_click := false
var _last_tap_msec := 0
var _last_tap_hex := ""
var _touches: Dictionary = {}       # touch index -> position, for pinch zoom
var _pinch_dist := 0.0
var _last_touch_at := 0            # ms; keeps emulated mouse from double-handling

const BOARD_BG := Color(0.043, 0.035, 0.027)
const GRID_COLOR := Color(0.08, 0.07, 0.05, 0.20)
const AXIS_COLOR := Color(0.42, 0.44, 0.35)
const SOVIET_COLOR := Color(0.63, 0.29, 0.22)
const TARGET_COLOR := Color(0.72, 0.26, 0.18)


func setup(game_state, texture: Texture2D, counters: Dictionary) -> void:
	state = game_state
	map_texture = texture
	counter_textures = counters
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	_recalc_fit()
	focus_hex("47.09")


func zoom_in() -> void:
	_zoom_at(size * 0.5, 1.18)


func zoom_out() -> void:
	_zoom_at(size * 0.5, 1.0 / 1.18)


func _logical_size() -> Vector2:
	if state != null:
		var wh = state.map.get("meta", {}).get("image_wh", [])
		if wh is Array and wh.size() == 2:
			return Vector2(float(wh[0]), float(wh[1]))
	if map_texture != null:
		return map_texture.get_size()
	return Vector2.ZERO


func _recalc_fit() -> void:
	if map_texture == null:
		return
	var ts := _logical_size()
	if ts.x <= 0 or ts.y <= 0:
		return
	_fit_scale = min(size.x / ts.x, size.y / ts.y)
	queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_recalc_fit()


func _scale() -> float:
	return _fit_scale * zoom


func map_to_screen(p: Vector2) -> Vector2:
	return (p - view_center) * _scale() + size * 0.5


func screen_to_map(p: Vector2) -> Vector2:
	return (p - size * 0.5) / _scale() + view_center


func focus_hex(hx: String) -> void:
	if state == null or not state.hexes.has(hx):
		return
	var h = state.hexes[hx]
	view_center = Vector2(float(h["cx"]), float(h["cy"]))
	queue_redraw()


func set_highlights(d: Dictionary) -> void:
	highlights = d
	queue_redraw()


func clear_selection_highlights() -> void:
	highlights.clear()


func clear_selection() -> void:
	selected_hex = ""
	selected_unit = ""
	selected_units.clear()
	target_hex = ""
	mode = "normal"
	highlights.clear()
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if state == null:
		return
	# Android emits magnify gestures for pinch when pan/scale gestures are on.
	if event is InputEventMagnifyGesture:
		var mg := event as InputEventMagnifyGesture
		_zoom_at(mg.position, mg.factor)
		accept_event()
		return
	# Touch already handled below: drop the mouse events the engine synthesises
	# from it so a swipe does not pan twice.
	if (event is InputEventMouseButton or event is InputEventMouseMotion) \
			and Time.get_ticks_msec() - _last_touch_at < 60:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_at(mb.position, 1.18)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_at(mb.position, 1.0 / 1.18)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.double_click:
				_suppress_click = true
				var hx_double := pick_hex(mb.position)
				if hx_double != "":
					hex_double_clicked.emit(hx_double)
				accept_event()
			elif mb.pressed:
				_suppress_click = false
				_drag_start = mb.position
				_drag_last = mb.position
				_dragging = true
				_moved = false
				_press_time = 0.0
			else:
				if _dragging and not _moved and not _suppress_click:
					var hx := pick_hex(mb.position)
					if hx != "":
						hex_clicked.emit(hx)
				_dragging = false
				_suppress_click = false
				accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			var hx2 := pick_hex(mb.position)
			if hx2 != "":
				hex_long_pressed.emit(hx2)
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		if mm.position.distance_to(_drag_start) > 6.0:
			_moved = true
		if _moved:
			view_center -= mm.relative / _scale()
			_clamp_view()
			queue_redraw()
			accept_event()
	elif event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		_last_touch_at = Time.get_ticks_msec()
		if st.pressed:
			_touches[st.index] = st.position
			if _touches.size() >= 2:
				_dragging = false
				_moved = true
				_pinch_dist = _touch_distance()
				accept_event()
				return
			_drag_start = st.position
			_drag_last = st.position
			_dragging = true
			_moved = false
		else:
			_touches.erase(st.index)
			if _touches.size() < 2:
				_pinch_dist = 0.0
			if _touches.size() == 0 and _dragging and not _moved:
				var hx3 := pick_hex(st.position)
				if hx3 != "":
					var now := Time.get_ticks_msec()
					if hx3 == _last_tap_hex and now - _last_tap_msec <= 320:
						_last_tap_hex = ""
						_last_tap_msec = 0
						hex_double_clicked.emit(hx3)
					else:
						_last_tap_hex = hx3
						_last_tap_msec = now
						hex_clicked.emit(hx3)
			if _touches.size() == 0:
				_dragging = false
			accept_event()
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		_last_touch_at = Time.get_ticks_msec()
		_touches[sd.index] = sd.position
		if _touches.size() >= 2:
			# Two fingers: pinch zoom around the midpoint, no panning.
			var d := _touch_distance()
			if _pinch_dist > 1.0 and d > 1.0:
				_zoom_at(_touch_mid(), d / _pinch_dist)
			_pinch_dist = d
			_dragging = false
			_moved = true
			accept_event()
			return
		if _dragging:
			if sd.position.distance_to(_drag_start) > 6.0:
				_moved = true
			if _moved:
				view_center -= sd.relative / _scale()
				_clamp_view()
				queue_redraw()
				accept_event()


func _touch_mid() -> Vector2:
	var sum := Vector2.ZERO
	for k in _touches:
		sum += _touches[k]
	return sum / float(_touches.size())


func _touch_distance() -> float:
	var keys := _touches.keys()
	if keys.size() < 2:
		return 0.0
	return (_touches[keys[0]] as Vector2).distance_to(_touches[keys[1]] as Vector2)


func _zoom_at(pos: Vector2, factor: float) -> void:
	var before := screen_to_map(pos)
	zoom = clampf(zoom * factor, 0.8, 8.0)
	var after := screen_to_map(pos)
	view_center += before - after
	_clamp_view()
	queue_redraw()


func _clamp_view() -> void:
	if map_texture == null:
		return
	var ts := _logical_size()
	var half := size * 0.5 / _scale()
	view_center.x = clampf(view_center.x, half.x * 0.6, ts.x - half.x * 0.6)
	view_center.y = clampf(view_center.y, half.y * 0.6, ts.y - half.y * 0.6)


func pick_hex(pos: Vector2) -> String:
	if state == null:
		return ""
	var mp := screen_to_map(pos)
	var best := ""
	var best_d := INF
	for hx in state.hexes:
		var h = state.hexes[hx]
		var d := mp.distance_squared_to(Vector2(float(h["cx"]), float(h["cy"])))
		if d < best_d:
			best_d = d
			best = hx
	var radius := float(state.hexes.get(best, {}).get("terrain_confidence", 1.0))
	var limit := 60.0 * _scale()
	if best_d <= limit * limit:
		return best
	return ""


func _draw_wash(hexes: Dictionary, ratio: float, view_rect: Rect2, ring: bool) -> void:
	var r := 59.7 * _scale() * ratio
	for hx in hexes:
		if not state.hexes.has(hx):
			continue
		var h = state.hexes[hx]
		var c := map_to_screen(Vector2(float(h["cx"]), float(h["cy"])))
		if not view_rect.has_point(c):
			continue
		var col: Color = hexes[hx]
		draw_colored_polygon(HexGrid.hex_corners(c, r), col)
		if ring:
			draw_polyline(HexGrid.hex_polyline(c, r), Color(col.r, col.g, col.b, 0.72), 1.8, true)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BOARD_BG)
	if map_texture == null or state == null:
		return
	var s := _scale()
	var ts := _logical_size()
	var origin := map_to_screen(Vector2.ZERO)
	draw_texture_rect(map_texture, Rect2(origin, ts * s), false)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.03, 0.02, 0.05))

	# Hex grid + selection fills.
	var view_rect := Rect2(Vector2.ZERO, size).grow(40.0)
	for hx in state.hexes:
		var h = state.hexes[hx]
		var c := map_to_screen(Vector2(float(h["cx"]), float(h["cy"])))
		var r := 59.7 * s
		if not view_rect.has_point(c):
			continue
		if highlights.has(hx):
			var col: Color = highlights[hx]
			var pts := HexGrid.hex_corners(c, r * 0.98)
			draw_colored_polygon(pts, col)
			draw_polyline(HexGrid.hex_polyline(c, r * 0.98),
				Color(col.r, col.g, col.b, 0.98), 2.0, true)
		if zoom >= 3.4:
			draw_polyline(HexGrid.hex_polyline(c, r), GRID_COLOR, 1.0, true)
		if hx == selected_hex:
			draw_polyline(HexGrid.hex_polyline(c, r), Color(1.0, 0.82, 0.25), 2.2, true)

	# Player overlays (ZOC / supply) sit under the counters.
	_draw_wash(overlay_zoc, 0.97, view_rect, true)
	_draw_wash(overlay_zoc_alt, 0.85, view_rect, true)
	for hx in overlay_supply:
		if not state.hexes.has(hx):
			continue
		var hsu = state.hexes[hx]
		var csu := map_to_screen(Vector2(float(hsu["cx"]), float(hsu["cy"])))
		if not view_rect.has_point(csu):
			continue
		draw_colored_polygon(HexGrid.hex_corners(csu, 59.7 * s * 0.97), overlay_supply[hx])

	# VP markers.
	if show_vp:
		for loc in state.scenario.get("victory", {}).get("locations", []):
			if bool(loc.get("entryOnly", false)):
				continue
			for hx in loc.get("hexes", []):
				if not state.hexes.has(hx):
					continue
				var h2 = state.hexes[hx]
				var c2 := map_to_screen(Vector2(float(h2["cx"]), float(h2["cy"])))
				if not view_rect.has_point(c2):
					continue
				var r2 := 59.7 * s
				draw_circle(c2, maxf(3.0, r2 * 0.16), Color(0.95, 0.78, 0.2, 0.85))
				if s > 0.14:
					draw_string(ThemeDB.fallback_font, c2 + Vector2(-r2 * 0.22, r2 * 0.08), "VP",
						HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, int(r2 * 0.26)), Color(0.1, 0.1, 0.1))

	# Units.
	for hx in state.hexes:
		var ids: Array = state.hex_units(hx)
		if ids.is_empty():
			continue
		var h3 = state.hexes[hx]
		var c3 := map_to_screen(Vector2(float(h3["cx"]), float(h3["cy"])))
		if not view_rect.has_point(c3):
			continue
		var r3 := 59.7 * s
		ids.sort_custom(func(a, b): return state.printed_attack(a) > state.printed_attack(b))
		var top: String = ids[0]
		var w: float = maxf(14.0, r3 * 1.35)
		var hgt: float = w
		var rect := Rect2(c3 - Vector2(w, hgt) * 0.5, Vector2(w, hgt))
		var tex: Texture2D = counter_textures.get(top, null)
		var def_img := str(state.unit_def(top).get("image", "")).get_basename()
		if bool(state.unit_state[top].get("step_loss", false)):
			var back_img := str(state.unit_def(top).get("back_image", "")).get_basename()
			if back_img != "" and counter_textures.has(back_img):
				def_img = back_img
		tex = counter_textures.get(def_img, tex)
		if tex != null:
			draw_texture_rect(tex, rect, false)
		else:
			draw_rect(rect, Color(0.4, 0.4, 0.4))
		var side_col := AXIS_COLOR if state.unit_side(top) == "axis" else SOVIET_COLOR
		draw_rect(rect, side_col, false, maxf(1.0, r3 * 0.06))
		if bool(state.unit_state[top].get("step_loss", false)):
			# Back-side art is missing for many counters; mark reduced units explicitly.
			draw_circle(rect.position + Vector2(maxf(3.0, r3 * 0.16), maxf(3.0, r3 * 0.16)),
				maxf(2.5, r3 * 0.12), Color(0.95, 0.3, 0.2))
		if top == selected_unit or selected_units.has(top):
			draw_rect(rect.grow(maxf(1.5, r3 * 0.08)), selection_color, false, maxf(1.5, r3 * 0.08))
		if state.is_dg(top):
			draw_rect(rect, Color(0.95, 0.2, 0.15, 0.55), true)
		if ids.size() > 1:
			var badge := c3 + Vector2(w * 0.42, -hgt * 0.42)
			draw_circle(badge, maxf(4.0, r3 * 0.18), Color(0.08, 0.08, 0.09, 0.9))
			draw_string(ThemeDB.fallback_font, badge + Vector2(-maxf(2.5, r3 * 0.12), maxf(2.5, r3 * 0.1)),
				str(ids.size()), HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, int(r3 * 0.24)), Color(1, 1, 1))
		if state.is_oos(top) and s > 0.12:
			draw_string(ThemeDB.fallback_font, c3 + Vector2(-w * 0.5, hgt * 0.65), "OOS",
				HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(7, int(r3 * 0.22)), Color(1.0, 0.55, 0.2))

	# Draw the selected/target hex outline last so counters do not hide it.
	if target_hex != "" and state.hexes.has(target_hex):
		var ht = state.hexes[target_hex]
		var ct := map_to_screen(Vector2(float(ht["cx"]), float(ht["cy"])))
		var rt := 59.7 * s
		draw_polyline(HexGrid.hex_polyline(ct, rt), TARGET_COLOR, 2.6, true)
	if selected_hex != "" and state.hexes.has(selected_hex):
		var hs = state.hexes[selected_hex]
		var cs := map_to_screen(Vector2(float(hs["cx"]), float(hs["cy"])))
		var rs := 59.7 * s
		draw_polyline(HexGrid.hex_polyline(cs, rs), selection_color, 2.4, true)


