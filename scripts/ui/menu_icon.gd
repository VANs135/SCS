class_name MenuIcon
extends Control

## 菜单图标一律用几何图形画，不走字体：`▶ ⚔ ⚙` 这类字符在默认字体里缺字形，
## 会落到彩色 emoji 字体上，字号和基线都不受控，画出来就跑偏、出框。
## 这里把常用图标收成一组矢量画法，位置由 Control 的矩形决定，居中由代码保证。

var kind := "play"
var color := Color(0.96, 0.91, 0.82)


func _init(icon_kind: String = "play", icon_color: Color = Color(0.96, 0.91, 0.82)) -> void:
	kind = icon_kind
	color = icon_color
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	# 统一在 16×16 的局部坐标里画，再按控件短边缩放进中心。
	var s := minf(size.x, size.y)
	if s <= 0.0:
		return
	var u := s / 16.0
	var o := Vector2((size.x - s) * 0.5, (size.y - s) * 0.5)
	match kind:
		"play":
			_poly([Vector2(5.0, 2.8), Vector2(13.2, 8.0), Vector2(5.0, 13.2)], o, u)
		"swords":
			# 交叉的两把军刀：收尖的刃 + 护手 + 短柄，别画成两个大叉条。
			_blade(Vector2(6.4, 9.6), Vector2(12.9, 3.1), o, u, 2.0)
			_blade(Vector2(9.6, 9.6), Vector2(3.1, 3.1), o, u, 2.0)
		"gear":
			# 粗一点的齿 + 内圈，避免细辐条看起来像太阳。
			var c := Vector2(8.0, 8.0)
			for i in 8:
				var a := TAU * float(i) / 8.0
				_line(c + Vector2(cos(a), sin(a)) * 4.2, c + Vector2(cos(a), sin(a)) * 6.5,
					o, u, 2.6)
			draw_arc(o + c * u, 3.7 * u, 0.0, TAU, 28, color, 2.1 * u, true)
		"circle":
			draw_arc(o + Vector2(8.0, 8.0) * u, 5.6 * u, 0.0, TAU, 32, color, 1.5 * u, true)
			draw_arc(o + Vector2(8.0, 8.0) * u, 1.7 * u, 0.0, TAU, 20, color, 1.5 * u, true)
		"flag":
			_line(Vector2(4.6, 2.6), Vector2(4.6, 13.6), o, u, 1.8)
			_poly([Vector2(4.6, 2.8), Vector2(12.8, 5.0), Vector2(4.6, 8.6)], o, u)
		"book":
			# 摊开的说明册：左右两页 + 中缝，小尺寸下比一个“?”更稳定。
			_poly([Vector2(2.6, 4.2), Vector2(7.7, 5.2), Vector2(7.7, 12.8),
				Vector2(2.6, 11.8)], o, u)
			_poly([Vector2(8.3, 5.2), Vector2(13.4, 4.2), Vector2(13.4, 11.8),
				Vector2(8.3, 12.8)], o, u)
			_line(Vector2(8.0, 5.0), Vector2(8.0, 13.1), o, u, 1.2)
		"home":
			# 联机大厅 = 一间房：屋顶 + 墙体，小尺寸下比连线图更不容易糊成一团。
			_line(Vector2(2.4, 8.4), Vector2(8.0, 3.0), o, u, 1.9)
			_line(Vector2(8.0, 3.0), Vector2(13.6, 8.4), o, u, 1.9)
			_line(Vector2(3.9, 7.8), Vector2(3.9, 13.6), o, u, 1.5)
			_line(Vector2(12.1, 7.8), Vector2(12.1, 13.6), o, u, 1.5)
			_line(Vector2(3.9, 13.6), Vector2(12.1, 13.6), o, u, 1.5)
			_line(Vector2(7.1, 13.6), Vector2(7.1, 10.2), o, u, 1.3)
			_line(Vector2(7.1, 10.2), Vector2(8.9, 10.2), o, u, 1.3)
			_line(Vector2(8.9, 10.2), Vector2(8.9, 13.6), o, u, 1.3)
		"star":
			_poly(_star_points(8.0, 8.0, 7.0, 2.9), o, u)
		"cross":
			_line(Vector2(8.0, 3.0), Vector2(8.0, 13.0), o, u, 2.4)
			_line(Vector2(3.0, 8.0), Vector2(13.0, 8.0), o, u, 2.4)
		"folder":
			# 读取存档 = 文件夹：上沿带标签的盖 + 主体，小尺寸下比软盘好认。
			_poly([Vector2(2.2, 4.2), Vector2(6.3, 4.2), Vector2(7.5, 5.8), Vector2(13.8, 5.8),
				Vector2(13.8, 12.6), Vector2(2.2, 12.6)], o, u)
		_:
			draw_arc(o + Vector2(8.0, 8.0) * u, 6.0 * u, 0.0, TAU, 32, color, 1.5 * u, true)


## 一把刀的刃（从刀柄基部 b 收到刀尖 t）、护手与柄。
func _blade(b: Vector2, t: Vector2, o: Vector2, u: float, width: float) -> void:
	var d := (t - b).normalized()
	var n := Vector2(-d.y, d.x)
	var half = width * 0.5
	_poly([b + n * half, t, b - n * half], o, u)
	_line(b + n * (width * 0.9), b - n * (width * 0.9), o, u, 1.6)
	_line(b - d * 1.7, b - d * 0.3, o, u, 1.9)
	draw_circle(o + (b - d * 1.9) * u, 0.8 * u, color)


func _line(a: Vector2, b: Vector2, o: Vector2, u: float, width: float) -> void:
	draw_line(o + a * u, o + b * u, color, width * u, true)


func _poly(points: Array, o: Vector2, u: float) -> void:
	var pts := PackedVector2Array()
	for p in points:
		pts.append(o + (p as Vector2) * u)
	draw_colored_polygon(pts, color)


func _star_points(cx: float, cy: float, outer: float, inner: float) -> Array:
	var out: Array = []
	for i in 10:
		var a := -PI * 0.5 + TAU * float(i) / 10.0
		var r := outer if i % 2 == 0 else inner
		out.append(Vector2(cx + cos(a) * r, cy + sin(a) * r))
	return out
