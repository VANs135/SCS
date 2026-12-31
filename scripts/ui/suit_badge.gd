extends Control

## 联机玩家花色小角标：等待室显示自己的花色，与盘面算子右上角角标同一套序号。
## 0=♠ 1=♥ 2=♣ 3=♦；矢量绘制，不依赖字体是否自带扑克牌符号。

var suit := -1


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	if suit < 0 or suit > 3 or size.x <= 0.0 or size.y <= 0.0:
		return
	var c := size * 0.5
	var r := minf(size.x, size.y) * 0.40
	draw_circle(c, r + maxf(1.0, r * 0.22), Color(0.05, 0.04, 0.03, 0.92))
	draw_circle(c, r, Color(0.97, 0.94, 0.86, 0.97))
	var red := suit == 1 or suit == 3
	var col := Color(0.74, 0.12, 0.10) if red else Color(0.12, 0.10, 0.08)
	var k := r * 0.84
	match suit:
		0:
			draw_circle(c + Vector2(-0.32 * k, 0.10 * k), 0.42 * k, col)
			draw_circle(c + Vector2(0.32 * k, 0.10 * k), 0.42 * k, col)
			draw_colored_polygon(PackedVector2Array([
				c + Vector2(-0.62 * k, 0.02 * k), c + Vector2(0.62 * k, 0.02 * k),
				c + Vector2(0, -0.80 * k)]), col)
			draw_colored_polygon(PackedVector2Array([
				c + Vector2(-0.12 * k, 0.42 * k), c + Vector2(0.12 * k, 0.42 * k),
				c + Vector2(0.30 * k, 0.82 * k), c + Vector2(-0.30 * k, 0.82 * k)]), col)
		1:
			draw_circle(c + Vector2(-0.34 * k, -0.18 * k), 0.40 * k, col)
			draw_circle(c + Vector2(0.34 * k, -0.18 * k), 0.40 * k, col)
			draw_colored_polygon(PackedVector2Array([
				c + Vector2(-0.72 * k, -0.05 * k), c + Vector2(0.72 * k, -0.05 * k),
				c + Vector2(0, 0.78 * k)]), col)
		2:
			draw_circle(c + Vector2(0, -0.40 * k), 0.36 * k, col)
			draw_circle(c + Vector2(-0.44 * k, 0.16 * k), 0.36 * k, col)
			draw_circle(c + Vector2(0.44 * k, 0.16 * k), 0.36 * k, col)
			draw_colored_polygon(PackedVector2Array([
				c + Vector2(-0.10 * k, 0.10 * k), c + Vector2(0.10 * k, 0.10 * k),
				c + Vector2(0.28 * k, 0.82 * k), c + Vector2(-0.28 * k, 0.82 * k)]), col)
		3:
			draw_colored_polygon(PackedVector2Array([
				c + Vector2(0, -0.82 * k), c + Vector2(0.62 * k, 0),
				c + Vector2(0, 0.82 * k), c + Vector2(-0.62 * k, 0)]), col)
