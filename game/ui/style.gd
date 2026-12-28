class_name Style
## Colors and control styles shared by the menu and the battle screen.

const INK := Color(0.93, 0.92, 0.86)
const PANEL := Color(0.07, 0.08, 0.06, 0.78)
const RED := Color(1.0, 0.42, 0.34)
const BLUE := Color(0.47, 0.68, 1.0)
const GOLD := Color(0.95, 0.8, 0.42)
const GOOD := Color(0.62, 0.78, 0.5)
const WARN := Color(0.97, 0.74, 0.24)
const BAD := Color(0.93, 0.27, 0.2)

static func team(i: int) -> Color:
	return [RED, BLUE, Color(0.75, 0.75, 0.72)][clampi(i, 0, 2)]

static func theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 16
	for k: String in ["Button", "OptionButton"]:
		t.set_stylebox("normal", k, _box(Color(0.17, 0.185, 0.14), Color(0.27, 0.29, 0.21)))
		t.set_stylebox("hover", k, _box(Color(0.22, 0.24, 0.175), Color(0.45, 0.47, 0.33)))
		t.set_stylebox("pressed", k, _box(Color(0.27, 0.29, 0.19), Color(0.85, 0.72, 0.36)))
		t.set_stylebox("disabled", k, _box(Color(0.115, 0.125, 0.10), Color(0.17, 0.18, 0.14)))
		t.set_stylebox("focus", k, StyleBoxEmpty.new())
		t.set_color("font_color", k, INK)
		t.set_color("font_disabled_color", k, Color(INK, 0.35))
	t.set_stylebox("normal", "LineEdit", _box(Color(0.075, 0.082, 0.065), Color(0.27, 0.29, 0.21)))
	t.set_stylebox("focus", "LineEdit", _box(Color(0.075, 0.082, 0.065), Color(0.6, 0.55, 0.32)))
	t.set_stylebox("panel", "PanelContainer", _box(Color(0.085, 0.095, 0.075, 0.96), Color(0.27, 0.29, 0.21), 18))
	return t

static func _box(c: Color, border: Color, margin := 9) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = c
	s.border_color = border
	s.set_border_width_all(2)
	s.set_corner_radius_all(3)
	s.set_content_margin_all(margin)
	return s

static func label(text: String, px: int, color := INK) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", color)
	return l

static func row(parent: Node, gap := 14) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", gap)
	parent.add_child(r)
	return r

static func button(text: String, width: float, act: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(width, 42)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(act)
	return b

static func money(n: int) -> String:
	var s := str(absi(n))
	if s.length() > 3:
		s = s.left(-3) + "," + s.right(3)
	return ("-$" if n < 0 else "$") + s
