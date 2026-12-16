extends RefCounted
## Layout lives in the original map's coordinate space. Zoom and pan only
## transform the cached marker rectangles; no game rules run in draw().

var values := {}
var markers: Array = []
var captions := {}
var start_box := Rect2()
var start_hint := ""
var air_title := ""
var _card_area := Rect2()
var _boxes := {}
var _tracks := {}
var _bindings: Array = []
var _compact_digits := false
var _marker_max := 80.0


static func box(bounds: Array) -> Rect2:
	return Rect2(bounds[0], bounds[1], bounds[2] - bounds[0], bounds[3] - bounds[1])


func _init(layout: Dictionary, texture_loader: Callable) -> void:
	air_title = layout["caption"]
	_compact_digits = bool(layout.get("compactDigits", false))
	_marker_max = float(layout.get("markerMax", 80.0))
	for card in layout["cards"]:
		var area := box(card["rect"])
		_card_area = _card_area.merge(area) if _card_area.has_area() else area
	for track in layout["tracks"]:
		var cells := {}
		for i in track["values"].size():
			cells[int(track["values"][i])] = box(track["boxes"][i])
		_tracks[track["id"]] = {"bounds": box(track["rect"]), "cells": cells,
			"orientation": track["orientation"]}
	for binding in layout["bindings"]:
		var spec: Dictionary = binding.duplicate()
		var group: String = spec["group"]
		_tracks[spec["track"]]["group"] = group
		for place in ["ones", "tens"]:
			var path: String = layout["markers"][spec[place]]
			spec[place] = texture_loader.call(path)
		_bindings.append(spec)
	for item in layout["boxes"]:
		_boxes[box(item["rect"])] = item["name"]
		if item["id"] == layout.get("startBox"):
			start_box = box(item["rect"])
			start_hint = item["name"]


func sync(next: Dictionary) -> void:
	if values == next:
		return
	values = next.duplicate()
	markers.clear()
	captions.clear()
	var stacks := {}
	for spec in _bindings:
		var track: Dictionary = _tracks[spec["track"]]
		if not values.has(spec["metric"]):
			continue
		var amount := int(values[spec["metric"]])
		# 无限池（-1）不占轨道；没这个池的剧本也不画空标记。
		if amount < 0:
			continue
		var group: String = spec["group"]
		var label := "%s %d" % [spec["label"], amount]
		captions[group] = str(captions[group]) + "  ·  " + label if captions.has(group) else label
		var places := [10, 1]
		if _compact_digits:
			# 只放有数字的那一位；0 用一枚 x1 停在 0 格，避免空池也占两枚。
			places = []
			if amount == 0:
				places = [1]
			else:
				if int(amount / 10) > 0:
					places.append(10)
				if amount % 10 > 0:
					places.append(1)
		for multiple in places:
			var digit := int(amount / multiple) % 10
			var cell: Rect2 = track["cells"][digit]
			var texture: Texture2D = spec["tens" if multiple == 10 else "ones"]
			var token := {"metric": spec["metric"], "multiple": multiple, "digit": digit,
				"cell": cell, "texture": texture, "group": group, "orientation": track["orientation"]}
			stacks.get_or_add(cell, []).append(token)
	if int(values.get("reserved", 0)) > 0:
		captions["airlift"] += "  ·  预留 %d" % values["reserved"]
	if values.get("night", false):
		captions["airlift"] += "  ·  夜间停飞"
	for cell in stacks:
		_arrange(cell, stacks[cell])


func _arrange(cell: Rect2, tokens: Array) -> void:
	# Leave the printed digits clear along the top or the left. Each marker
	# has a distinct slot even when all six share zero.
	var n := tokens.size()
	var area := cell.grow(-3.0)
	if tokens[0]["orientation"] == "h":
		area = area.grow_side(SIDE_TOP, -cell.size.y * 0.33)
	else:
		area = area.grow_side(SIDE_LEFT, -cell.size.x * 0.25)
	var cols := 1 if n == 1 else (2 if n <= 4 else 3)
	var rows := ceili(float(n) / cols)
	var width := minf(_marker_max, minf(area.size.x / cols, area.size.y / rows) - 2.0)
	var step := width + 2.0
	for i in n:
		var row := int(i / cols)
		var count := mini(cols, n - row * cols)
		var offset := Vector2(i % cols - (count - 1) * 0.5, row - (rows - 1) * 0.5)
		var center := area.get_center() + offset * step
		var token: Dictionary = tokens[i]
		token["rect"] = Rect2(center - Vector2.ONE * width * 0.5, Vector2.ONE * width)
		markers.append(token)


func in_card_area(mp: Vector2) -> bool:
	return _card_area.has_point(mp)


func key_at(mp: Vector2) -> String:
	for rect in _boxes:
		if rect.has_point(mp):
			return _boxes[rect]
	for id in _tracks:
		var track: Dictionary = _tracks[id]
		if track["bounds"].has_point(mp):
			return track["group"]
	return ""


func draw_on(board, visible_rect: Rect2) -> void:
	var scale: float = board._scale()
	var outline := Rect2(board.map_to_screen(start_box.position), start_box.size * scale)
	if start_box.has_area() and visible_rect.intersects(outline):
		board.draw_rect(outline, Color(1.0, 0.72, 0.16, 0.19))
		board.draw_rect(outline.grow(-1.0), Color("#975226"), false, 2.5)
		board.draw_rect(outline.grow(-2.0), Color("#ffc956"), false, 1.2)
	for token in markers:
		var region: Rect2 = token["rect"]
		var rect := Rect2(board.map_to_screen(region.position), region.size * scale)
		if visible_rect.intersects(rect) and token["texture"] != null:
			board.draw_rect(rect.grow(0.65), Color(0.13, 0.12, 0.08, 0.75))
			board.draw_texture_rect(token["texture"], rect, false)
