class_name Menu
extends Control
## Start screen: name, team, tank, then join a server or host one.

signal join(address: String)
signal host(map: String)

var settings: ConfigFile
var choice := {"name": "Player", "team": 0, "tank": 1}
var message: Label
var address: LineEdit
var map_pick: OptionButton
var team_buttons: Array[Button] = []
var tank_buttons: Array[Button] = []
const INK := Color(0.93, 0.92, 0.86)

func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	choice.name = settings.get_value("player", "name", "Player %d" % randi_range(100, 999))
	choice.team = settings.get_value("player", "team", 0)
	choice.tank = settings.get_value("player", "tank", 1)
	theme = _theme()
	var bg := ColorRect.new()
	bg.color = Color(0.105, 0.115, 0.09)
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(bg)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(center)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	v.custom_minimum_size.x = 1080
	center.add_child(v)
	v.add_child(_label("TANK COUNTER-STRIKE", 44))
	message = _label("Choose a side and a tank, then join a server or host your own.", 17, Color(INK, 0.75))
	v.add_child(message)
	var row := _row(v)
	row.add_child(_label("Name", 16))
	var name_box := LineEdit.new()
	name_box.text = choice.name
	name_box.max_length = 20
	name_box.custom_minimum_size.x = 240
	name_box.text_changed.connect(func(t: String) -> void: choice.name = t)
	row.add_child(name_box)
	for i in 2:
		var b := Button.new()
		b.text = ["Red team", "Blue team"][i]
		b.toggle_mode = true
		b.custom_minimum_size = Vector2(160, 42)
		b.add_theme_color_override("font_color", [Hud.RED, Hud.BLUE][i])
		b.pressed.connect(func() -> void: _pick_team(i))
		team_buttons.append(b)
		row.add_child(b)
	var cards := _row(v)
	for i in Defs.TANK_IDS.size():
		cards.add_child(_card(i))
	var go := _row(v)
	address = LineEdit.new()
	address.text = settings.get_value("server", "address", "127.0.0.1")
	address.placeholder_text = "Server address, for example 192.168.1.20"
	address.custom_minimum_size.x = 380
	address.text_submitted.connect(func(_t: String) -> void: _go())
	go.add_child(address)
	var jb := Button.new()
	jb.text = "Join server"
	jb.custom_minimum_size = Vector2(150, 46)
	jb.pressed.connect(_go)
	go.add_child(jb)
	var gap := Control.new()
	gap.size_flags_horizontal = SIZE_EXPAND_FILL
	go.add_child(gap)
	map_pick = OptionButton.new()
	for m in Defs.MAPS:
		map_pick.add_item(m.capitalize())
	map_pick.custom_minimum_size = Vector2(190, 46)
	go.add_child(map_pick)
	var hb := Button.new()
	hb.text = "Host on this PC"
	hb.custom_minimum_size = Vector2(170, 46)
	hb.pressed.connect(func() -> void:
		_save()
		host.emit(Defs.MAPS[map_pick.selected]))
	go.add_child(hb)
	var extra := _row(v)
	extra.add_child(_label("Graphics", 15, Color(INK, 0.7)))
	var q := OptionButton.new()
	for t: String in ["Low", "Medium", "High"]:
		q.add_item(t)
	q.selected = settings.get_value("video", "quality", 1)
	q.item_selected.connect(func(i: int) -> void:
		settings.set_value("video", "quality", i)
		_save())
	extra.add_child(q)
	var full := CheckBox.new()
	full.text = "Full screen"
	full.button_pressed = settings.get_value("video", "full", false)
	full.toggled.connect(func(on: bool) -> void:
		settings.set_value("video", "full", on)
		_window()
		_save())
	extra.add_child(full)
	extra.add_child(_label("     Sound", 15, Color(INK, 0.7)))
	var vol := HSlider.new()
	vol.custom_minimum_size = Vector2(160, 24)
	vol.size_flags_vertical = SIZE_SHRINK_CENTER
	vol.value = settings.get_value("sound", "volume", 70)
	vol.value_changed.connect(func(x: float) -> void:
		settings.set_value("sound", "volume", x)
		_volume())
	extra.add_child(vol)
	v.add_child(_label("W A S D  drive      Mouse  aim      Left click  fire      1 2 3  shell type      Wheel  zoom      Right drag  turn the camera      Tab  scores      Esc  menu", 14, Color(INK, 0.6)))
	_pick_team(choice.team)
	_pick_tank(choice.tank)
	_volume()
	_window()

func _window() -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if settings.get_value("video", "full", false) else DisplayServer.WINDOW_MODE_WINDOWED)

func _volume() -> void:
	var x: float = settings.get_value("sound", "volume", 70)
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(0.0001, x / 100.0)))

func _go() -> void:
	_save()
	join.emit(address.text if address.text.strip_edges() != "" else "127.0.0.1")

func _save() -> void:
	for k: String in choice:
		settings.set_value("player", k, choice[k])
	settings.set_value("server", "address", address.text)
	settings.save("user://settings.cfg")

func say(text: String) -> void:
	message.text = text

func _pick_team(i: int) -> void:
	choice.team = i
	for k in 2:
		team_buttons[k].button_pressed = k == i

func _pick_tank(i: int) -> void:
	choice.tank = i
	for k in tank_buttons.size():
		tank_buttons[k].button_pressed = k == i

func _card(i: int) -> Button:
	var t := Defs.tank(i)
	var b := Button.new()
	b.toggle_mode = true
	b.custom_minimum_size = Vector2(258, 196)
	b.size_flags_horizontal = SIZE_EXPAND_FILL
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.text = "%s\n%s\n\nSpeed    %d km/h\nArmor    %d / %d / %d mm\nPierces  %d mm at 100 m\nReload   %s s\nSight    %d m" % [t.name.to_upper(), t.role, t.speed_kmh[0], t.armor.front, t.armor.side, t.armor.rear, t.pen[0], str(t.reload_s), t.sight_m]
	b.pressed.connect(func() -> void: _pick_tank(i))
	tank_buttons.append(b)
	return b

func _row(parent: Node) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 14)
	parent.add_child(r)
	return r

func _label(text: String, px: int, color := INK) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", color)
	return l

func _theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 16
	var make := func(c: Color, border: Color) -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = c
		s.border_color = border
		s.set_border_width_all(2)
		s.set_corner_radius_all(3)
		s.set_content_margin_all(10)
		return s
	for k: String in ["Button", "OptionButton"]:
		t.set_stylebox("normal", k, make.call(Color(0.17, 0.185, 0.14), Color(0.27, 0.29, 0.21)))
		t.set_stylebox("hover", k, make.call(Color(0.22, 0.24, 0.175), Color(0.45, 0.47, 0.33)))
		t.set_stylebox("pressed", k, make.call(Color(0.27, 0.29, 0.19), Color(0.85, 0.72, 0.36)))
		t.set_color("font_color", k, INK)
	t.set_stylebox("normal", "LineEdit", make.call(Color(0.075, 0.082, 0.065), Color(0.27, 0.29, 0.21)))
	return t
