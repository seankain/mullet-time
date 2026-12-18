@tool
class_name TransportButton
extends Button
## A media-transport button that draws its own icon, so it does not depend on
## the font having media symbols.

enum Glyph { START, STEP_BACK, REVERSE, PLAY, PAUSE, STEP_FORWARD, END }

@export var glyph := Glyph.PLAY:
	set(value):
		glyph = value
		queue_redraw()


func _draw() -> void:
	var color := get_theme_color("font_disabled_color" if disabled else "font_color")
	var s := minf(size.x, size.y) * 0.36
	var c := size * 0.5
	match glyph:
		Glyph.PLAY:
			_triangle(c, s, 1.0, color)
		Glyph.REVERSE:
			_triangle(c, s, -1.0, color)
		Glyph.PAUSE:
			_bar(c + Vector2(-s * 0.4, 0.0), s, color)
			_bar(c + Vector2(s * 0.4, 0.0), s, color)
		Glyph.STEP_FORWARD:
			_triangle(c + Vector2(-s * 0.2, 0.0), s * 0.8, 1.0, color)
			_bar(c + Vector2(s * 0.6, 0.0), s * 0.8, color)
		Glyph.STEP_BACK:
			_triangle(c + Vector2(s * 0.2, 0.0), s * 0.8, -1.0, color)
			_bar(c + Vector2(-s * 0.6, 0.0), s * 0.8, color)
		Glyph.END:
			_triangle(c + Vector2(-s * 0.55, 0.0), s * 0.7, 1.0, color)
			_triangle(c + Vector2(s * 0.1, 0.0), s * 0.7, 1.0, color)
			_bar(c + Vector2(s * 0.75, 0.0), s * 0.7, color)
		Glyph.START:
			_triangle(c + Vector2(s * 0.55, 0.0), s * 0.7, -1.0, color)
			_triangle(c + Vector2(-s * 0.1, 0.0), s * 0.7, -1.0, color)
			_bar(c + Vector2(-s * 0.75, 0.0), s * 0.7, color)


## A triangle of half-height h centred at c, pointing right (dir > 0) or left.
func _triangle(c: Vector2, h: float, dir: float, color: Color) -> void:
	var w := h * 0.9
	draw_colored_polygon(PackedVector2Array([
		c + Vector2(-w * 0.5 * dir, -h),
		c + Vector2(w * 0.5 * dir, 0.0),
		c + Vector2(-w * 0.5 * dir, h),
	]), color)


func _bar(c: Vector2, h: float, color: Color) -> void:
	var w := maxf(h * 0.28, 2.0)
	draw_rect(Rect2(c.x - w * 0.5, c.y - h, w, h * 2.0), color)
