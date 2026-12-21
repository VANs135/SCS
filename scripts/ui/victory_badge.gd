extends Control

## 地图堆叠取最高等级，展开后每枚算子独立标示。
var rank := 0


static func highest(marks: Dictionary, ids: Array) -> int:
	var result := 0
	if not marks.is_empty():
		for uid in ids:
			result = maxi(result, int(marks.get(uid, 0)))
	return result


static func paint(canvas: CanvasItem, rect: Rect2, level: int, fade := 1.0, inset := false) -> void:
	if level <= 0:
		return
	var radius := clampf(minf(rect.size.x, rect.size.y) * 0.186, 4.0, 13.0)
	var c := rect.position + Vector2.ONE * radius * (0.76 if inset else -0.20)
	var core := level >= 2
	var gold := Color(1.0, 0.80, 0.29, fade)
	var ink := Color(0.095, 0.061, 0.035, fade)
	canvas.draw_circle(c, radius + 1.0, ink, true, -1, true)
	canvas.draw_circle(c, radius, Color(0.8, 0.105, 0.075, fade) if core else ink, true, -1, true)
	if core:
		canvas.draw_arc(c, radius, 0, TAU, 24, Color(1, 0.86, 0.68, fade), 1.0, true)
	var star := PackedVector2Array()
	for i in 10:
		star.append(c + Vector2.UP.rotated(i * PI / 5) * radius * (0.85 if i % 2 == 0 else 0.39))
	canvas.draw_colored_polygon(star, Color(1, 1, 0.95, fade) if core else gold)


func _draw() -> void:
	paint(self, Rect2(Vector2.ZERO, size), rank, 1.0, true)
