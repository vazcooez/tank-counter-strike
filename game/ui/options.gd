class_name Options
extends PanelContainer
## Graphics, sound and keys. Used from the menu and during a battle.

var settings: ConfigFile
const RATES: Array[int] = [30, 60, 120, 0]
var waiting := ""
var key_buttons: Dictionary = {}

func _ready() -> void:
	theme = Style.theme()
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	add_child(v)
	v.add_child(Style.label("Settings", 26))
	var r := Style.row(v)
	r.add_child(Style.label("Graphics", 16))
	var q := OptionButton.new()
	for t: String in ["Low", "Medium", "High"]:
		q.add_item(t)
	q.selected = settings.get_value("video", "quality", 1)
	q.item_selected.connect(func(i: int) -> void:
		settings.set_value("video", "quality", i)
		_save())
	r.add_child(q)
	var rate := OptionButton.new()
	for n: int in RATES:
		rate.add_item("%d pictures a second" % n if n else "No limit", n)
	rate.selected = maxi(0, RATES.find(int(settings.get_value("video", "rate", 60))))
	rate.item_selected.connect(func(i: int) -> void:
		settings.set_value("video", "rate", RATES[i])
		window(settings)
		_save())
	r.add_child(rate)
	var full := CheckBox.new()
	full.text = "Full screen"
	full.button_pressed = settings.get_value("video", "full", false)
	full.toggled.connect(func(on: bool) -> void:
		settings.set_value("video", "full", on)
		window(settings)
		_save())
	r.add_child(full)
	r.add_child(Style.label("Sound", 16))
	var vol := HSlider.new()
	vol.custom_minimum_size = Vector2(180, 24)
	vol.size_flags_vertical = SIZE_SHRINK_CENTER
	vol.value = settings.get_value("sound", "volume", 70)
	vol.value_changed.connect(func(x: float) -> void:
		settings.set_value("sound", "volume", x)
		volume(settings))
	vol.drag_ended.connect(func(_c: bool) -> void: _save())
	r.add_child(vol)
	var r2 := Style.row(v)
	r2.add_child(Style.label("Mouse speed on foot and in the turret view", 16))
	var speed := HSlider.new()
	speed.custom_minimum_size = Vector2(260, 24)
	speed.size_flags_vertical = SIZE_SHRINK_CENTER
	speed.min_value = 0.2
	speed.max_value = 3.0
	speed.step = 0.05
	speed.value = settings.get_value("mouse", "speed", 1.0)
	var shows := Style.label("%.2f" % speed.value, 16)
	speed.value_changed.connect(func(x: float) -> void:
		settings.set_value("mouse", "speed", x)
		shows.text = "%.2f" % x)
	speed.drag_ended.connect(func(_c: bool) -> void: _save())
	r2.add_child(speed)
	r2.add_child(shows)
	v.add_child(Style.label("Graphics changes count from the next map. Click a key to change it, then press the new key or mouse button.", 14, Color(Style.INK, 0.65)))
	var columns := Style.row(v, 28)
	var grids: Array[GridContainer] = []
	for t: String in Keys.GROUPS:
		var side := VBoxContainer.new()
		columns.add_child(side)
		side.add_child(Style.label(t, 18, Style.GOLD))
		var g := GridContainer.new()
		g.columns = 2
		g.add_theme_constant_override("h_separation", 12)
		g.add_theme_constant_override("v_separation", 5)
		side.add_child(g)
		grids.append(g)
	for k: Array in Keys.LIST:
		var g := grids[k[3]]
		g.add_child(Style.label(k[1], 14))
		var b := Style.button("", 122, func() -> void:
			waiting = k[0]
			key_buttons[k[0]].text = "Press a key...")
		b.custom_minimum_size.y = 34
		b.add_theme_font_size_override("font_size", 14)
		key_buttons[k[0]] = b
		g.add_child(b)
	var end := Style.row(v)
	end.add_child(Style.button("Standard keys", 160, func() -> void:
		Keys.reset(settings)
		_save()
		_titles()))
	end.add_child(Style.button("Done", 160, func() -> void: visible = false))
	_titles()

func _titles() -> void:
	for k: String in key_buttons:
		key_buttons[k].text = Keys.title(k)

func _input(e: InputEvent) -> void:
	if waiting == "" or not visible or not (e is InputEventKey or e is InputEventMouseButton) or not e.pressed:
		return
	get_viewport().set_input_as_handled()
	var c := Keys.code(e)
	if c != 0 and c != KEY_ESCAPE and c != -MOUSE_BUTTON_WHEEL_UP and c != -MOUSE_BUTTON_WHEEL_DOWN:
		Keys.put(settings, waiting, c)
		_save()
	waiting = ""
	_titles()

func _save() -> void:
	settings.save("user://settings.cfg")

static func window(s: ConfigFile) -> void:
	Engine.max_fps = int(s.get_value("video", "rate", 60))
	if DisplayServer.get_name() != "headless":
		var want := DisplayServer.WINDOW_MODE_FULLSCREEN if s.get_value("video", "full", false) else DisplayServer.WINDOW_MODE_WINDOWED
		if DisplayServer.window_get_mode() != want and (want == DisplayServer.WINDOW_MODE_FULLSCREEN or DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN):
			DisplayServer.window_set_mode(want)

static func volume(s: ConfigFile) -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(0.0001, float(s.get_value("sound", "volume", 70)) / 100.0)))
