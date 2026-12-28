class_name Shop
extends PanelContainer
## The buy screen: tanks and items. The server decides; this only asks.

var client: GameClient
var cash: Label
var clock: Label
var buttons: Dictionary = {}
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
		var b := Style.button("%s\n%s" % [d.name, d.role], 100, func() -> void: client.ask("tank", {"kind": i}))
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
			by[d.group].add_theme_constant_override("separation", 8)
			by[d.group].custom_minimum_size.x = 224
			by[d.group].add_child(Style.label(d.group, 17, Color(Style.INK, 0.75)))
			cols.add_child(by[d.group])
		var b := Style.button("", 224, func() -> void: _click(id))
		b.custom_minimum_size.y = 84
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.add_theme_font_size_override("font_size", 14)
		b.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_RIGHT:
				client.ask("refund", {"item": id}))
		buttons[id] = b
		by[d.group].add_child(b)
	v.add_child(Style.label("Click to buy. Right-click to return something bought in this buy phase. Survivors keep their tank and items for the next round.", 14, Color(Style.INK, 0.65)))
	refresh()

func _click(id: String) -> void:
	if client.own.items.has(id) and id in client.own.bought:
		client.ask("refund", {"item": id})
	else:
		client.ask("buy", {"item": id})

func refresh() -> void:
	var own := client.own
	cash.text = Style.money(own.money)
	for i in tank_buttons.size():
		tank_buttons[i].set_pressed_no_signal(own.kind == i)
	for id: String in buttons:
		var d: Dictionary = Defs.items()[id]
		var b: Button = buttons[id]
		var have: bool = own.items.has(id) or (id == "smoke" and own.smoke > 0) or (id == "extinguisher" and own.douse > 0)
		var note := Style.money(d.price)
		if have:
			note = "Fitted" + (", right-click returns it" if id in own.bought else "")
		elif d.has("shell"):
			note += "   carrying %d" % client.me.shells[int(d.shell)]
		b.text = "%s\n%s\n%s" % [d.name, note, d.text]
		var full: bool = d.has("shell") and client.me.shells.size() == 3 and client.me.room_for_shells() < d.count
		b.disabled = not id in own.bought and (have or own.money < d.price or full)
		b.add_theme_color_override("font_disabled_color", Style.GOOD if have else Color(Style.INK, 0.35))

func _process(_dt: float) -> void:
	if visible:
		clock.text = "%d s left" % ceili(client.round_info.left)
