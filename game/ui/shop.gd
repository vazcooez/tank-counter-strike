class_name Shop
extends PanelContainer
## The buy screen: tanks and items. The server decides; this only asks.

var client: GameClient
var cash: Label
var clock: Label
var buttons: Dictionary = {}
var cards: Dictionary = {}          # id -> [picture, price label]
var shells_shown := PackedInt32Array()
var tank_buttons: Array[Button] = []

func _ready() -> void:
	theme = Style.theme()
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	add_child(v)
	var top := Style.row(v)
	top.add_child(Style.label("Shop", 26))
	cash = Style.label("", 26, Style.GOLD)
	cash.size_flags_horizontal = SIZE_EXPAND_FILL
	top.add_child(cash)
	clock = Style.label("", 18, Color(Style.INK, 0.75))
	top.add_child(clock)
	top.add_child(Style.button("Close (%s)" % Keys.title("shop"), 120, func() -> void: visible = false))
	var tanks := Style.row(v, 8)
	for i in Defs.TANK_IDS.size():
		var d := Defs.tank(i)
		var b := Style.button("", 100, func() -> void: client.ask("tank", {"kind": i}))
		b.custom_minimum_size.y = 92
		var r := HBoxContainer.new()
		r.set_anchors_and_offsets_preset(PRESET_FULL_RECT, PRESET_MODE_MINSIZE, 6)
		r.mouse_filter = MOUSE_FILTER_IGNORE
		b.add_child(r)
		r.add_child(_picture(Defs.TANK_IDS[i], Vector2(148, 78)))
		var text := Style.label("%s\n%s" % [d.name, d.role], 15)
		text.size_flags_vertical = SIZE_SHRINK_CENTER
		r.add_child(text)
		b.toggle_mode = true
		b.size_flags_horizontal = SIZE_EXPAND_FILL
		b.disabled = not Defs.TANK_IDS[i] in client.allowed
		tank_buttons.append(b)
		tanks.add_child(b)
	var cols := Style.row(v, 10)
	var by := {}
	for id: String in Defs.items():
		var d: Dictionary = Defs.items()[id]
		if not by.has(d.group):
			by[d.group] = VBoxContainer.new()
			by[d.group].add_theme_constant_override("separation", 6)
			by[d.group].custom_minimum_size.x = 288
			by[d.group].add_child(Style.label(d.group, 17, Color(Style.INK, 0.75)))
			cols.add_child(by[d.group])
		var b := Style.button("", 288, func() -> void: _click(id))
		b.custom_minimum_size.y = 108
		var c := VBoxContainer.new()
		c.set_anchors_and_offsets_preset(PRESET_FULL_RECT, PRESET_MODE_MINSIZE, 7)
		c.mouse_filter = MOUSE_FILTER_IGNORE
		c.add_theme_constant_override("separation", 0)
		b.add_child(c)
		c.add_child(Style.label(d.name, 15))
		var half := HBoxContainer.new()
		half.mouse_filter = MOUSE_FILTER_IGNORE
		half.add_theme_constant_override("separation", 8)
		c.add_child(half)
		var pic := _picture(id, Vector2(136, 70))
		half.add_child(pic)
		var side := VBoxContainer.new()
		side.mouse_filter = MOUSE_FILTER_IGNORE
		side.size_flags_horizontal = SIZE_EXPAND_FILL
		side.add_theme_constant_override("separation", 0)
		half.add_child(side)
		var note := Style.label("", 14, Style.GOLD)
		side.add_child(note)
		var about := Style.label(d.text, 12, Color(Style.INK, 0.68))
		about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		about.add_theme_constant_override("line_spacing", -2)
		side.add_child(about)
		cards[id] = [pic, note, c]
		b.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_RIGHT:
				client.ask("refund", {"item": id}))
		b.toggle_mode = true               # fitted items stay lit
		b.focus_mode = Control.FOCUS_NONE
		buttons[id] = b
		by[d.group].add_child(b)
	v.add_child(Style.label("Click to buy. Right-click to return something bought in this buy phase. Survivors keep their tank and items for the next round.", 14, Color(Style.INK, 0.65)))
	refresh()

static func _picture(id: String, size_px: Vector2) -> TextureRect:
	var t := TextureRect.new()
	t.texture = load("res://textures/items/%s.png" % id)
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.custom_minimum_size = size_px
	t.mouse_filter = MOUSE_FILTER_IGNORE
	return t

func _click(id: String) -> void:
	refresh.call_deferred()             # the click itself must not light the card
	if client.own.items.has(id) and id in client.own.bought:
		client.ask("refund", {"item": id})
	else:
		client.ask("buy", {"item": id})

func refresh() -> void:
	var own := client.own
	cash.text = Style.money(own.money)
	shells_shown = client.me.shells.duplicate()
	for i in tank_buttons.size():
		tank_buttons[i].set_pressed_no_signal(own.kind == i)
	for id: String in buttons:
		var d: Dictionary = Defs.items()[id]
		var b: Button = buttons[id]
		var have: bool = own.items.has(id) or (id == "smoke" and own.smoke > 0) or (id == "extinguisher" and own.douse > 0)
		var note := Style.money(d.price)
		if have:
			note = "Fitted, click to return" if id in own.bought else "Fitted"
		elif d.has("shell"):
			note += "  have %d" % client.me.shells[int(d.shell)]
		cards[id][1].text = note
		cards[id][1].add_theme_color_override("font_color", Style.GOOD if have else Style.GOLD)
		var full: bool = d.has("shell") and client.me.shells.size() == 3 and client.me.room_for_shells() < d.count
		b.disabled = not id in own.bought and (have or own.money < d.price or full)
		b.set_pressed_no_signal(have)
		cards[id][2].modulate.a = 0.38 if b.disabled and not have else 1.0

func _process(_dt: float) -> void:
	if visible:
		if shells_shown != client.me.shells:
			refresh()
		clock.text = "%d s left" % ceili(client.round_info.left)
