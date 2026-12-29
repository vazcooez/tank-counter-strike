class_name Menu
extends Control
## Start screen: name, team, tank, then join a server or host one.

signal join(address: String, password: String)
signal host(map: String, fill: int)

var settings: ConfigFile
var choice := {"name": "Player", "team": 0, "tank": 1}
var message: Label
var address: LineEdit
var password: LineEdit
var servers: VBoxContainer
var map_pick: OptionButton
var fill_pick: OptionButton
var money_pick: OptionButton
var minutes: LineEdit
var host_password: LineEdit
var team_buttons: Array[Button] = []
var tank_buttons: Array[Button] = []
var options: Options
var help: Help
var finder: PacketPeerUDP
var found: Dictionary = {}          # address -> what the server says about itself
var next_search := 0.0

func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	theme = Style.theme()
	choice.name = settings.get_value("player", "name", "Player %d" % randi_range(100, 999))
	choice.team = settings.get_value("player", "team", 0)
	choice.tank = settings.get_value("player", "tank", 1)
	var bg := ColorRect.new()
	bg.color = Color(0.105, 0.115, 0.09)
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(bg)
	var pic := TextureRect.new()
	pic.texture = load("res://textures/menu.jpg")
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	pic.modulate = Color(0.36, 0.36, 0.34)
	pic.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(pic)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(center)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	v.custom_minimum_size.x = 1120
	center.add_child(v)
	var top := Style.row(v)
	var title := Style.label("TANK COUNTER-STRIKE", 42)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	top.add_child(title)
	var version := Style.label(Defs.version(), 14, Color(Style.INK, 0.65))
	version.size_flags_vertical = SIZE_SHRINK_CENTER
	top.add_child(version)
	top.add_child(Style.button("One-shell kills", 160, func() -> void: help.open(Defs.tank(choice.tank))))
	top.add_child(Style.button("Settings", 120, func() -> void: options.visible = true))
	top.add_child(Style.button("Quit", 100, func() -> void: get_tree().quit()))
	message = Style.label("Choose a side and a tank, then join a server or host your own.", 17, Style.GOLD)
	v.add_child(message)
	var row := Style.row(v)
	row.add_child(Style.label("Name", 16))
	var name_box := _edit(row, choice.name, "", 240, 20)
	name_box.text_changed.connect(func(t: String) -> void: choice.name = t)
	for i in 3:
		var b := Style.button(["Red team", "Blue team", "Just watch"][i], 150, func() -> void: _pick_team(i))
		b.toggle_mode = true
		b.add_theme_color_override("font_color", Style.team(i))
		team_buttons.append(b)
		row.add_child(b)
	var cards := Style.row(v)
	for i in Defs.TANK_IDS.size():
		cards.add_child(_card(i))
	var two := Style.row(v, 24)
	var left := _column(two, "Join a server")
	servers = VBoxContainer.new()
	servers.add_theme_constant_override("separation", 6)
	left.add_child(servers)
	var by := Style.row(left, 8)
	address = _edit(by, settings.get_value("server", "address", ""), "Address, such as 192.168.1.20", 242, 100)
	password = _edit(by, "", "Password, if any", 158, 100)
	password.secret = true
	by.add_child(Style.button("Join", 90, func() -> void: _go(address.text)))
	address.text_submitted.connect(func(t: String) -> void: _go(t))
	var right := _column(two, "Host on this PC")
	var r1 := Style.row(right, 8)
	map_pick = OptionButton.new()
	for m in Defs.MAPS:
		map_pick.add_item(m.capitalize())
	map_pick.custom_minimum_size.x = 180
	r1.add_child(map_pick)
	fill_pick = OptionButton.new()
	for n: int in [0, 1, 3, 7, 15, 39]:
		fill_pick.add_item("No practice players" if n == 0 else "%d practice player%s" % [n, "" if n == 1 else "s"], n)
	fill_pick.selected = 3
	r1.add_child(fill_pick)
	var r2 := Style.row(right, 8)
	money_pick = OptionButton.new()
	for n: int in [1000, 2000, 4000, 8000, 16000]:
		money_pick.add_item("Start with " + Style.money(n), n)
	money_pick.selected = 2
	r2.add_child(money_pick)
	var r3 := Style.row(right, 8)
	r3.add_child(Style.label("Playing time per round", 16))
	minutes = _edit(r3, str(settings.get_value("server", "minutes", ServerConfig.ABOUT.round_minutes[0])), str(ServerConfig.ABOUT.round_minutes[0]), 100, 6)
	minutes.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	minutes.text_changed.connect(func(t: String) -> void:       # digits only
		var clean := ""
		for ch in t:
			clean += ch if ch in "0123456789" else ""
		if clean != t:
			minutes.text = clean
			minutes.caret_column = clean.length())
	r3.add_child(Style.label("minutes", 16))
	right.move_child(r3, r2.get_index())
	host_password = _edit(r2, "", "Password, if any", 150, 60)
	r2.add_child(Style.button("Host", 110, func() -> void:
		_save()
		host.emit(Defs.MAPS[map_pick.selected], fill_pick.get_selected_id())))
	options = Options.new()
	options.settings = settings
	options.visible = false
	var over := CenterContainer.new()
	over.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	over.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(over)
	over.add_child(options)
	help = Help.new()
	help.visible = false
	over.add_child(help)
	_pick_team(choice.team)
	_pick_tank(choice.tank)
	Options.volume(settings)
	Options.window(settings)
	_list()

func _column(parent: Node, title: String) -> VBoxContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = SIZE_EXPAND_FILL
	p.custom_minimum_size = Vector2(540, 230)
	parent.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	v.add_child(Style.label(title, 20))
	return v

func _edit(parent: Node, text: String, hint: String, width: float, most: int) -> LineEdit:
	var e := LineEdit.new()
	e.text = text
	e.placeholder_text = hint
	e.max_length = most
	e.custom_minimum_size.x = width
	parent.add_child(e)
	return e

## Minutes typed by the host; an empty box means the standard time.
func playing_time() -> int:
	var limits: Array = ServerConfig.LIMITS.round_minutes
	return clampi(int(minutes.text), limits[0], limits[1]) if minutes.text else int(ServerConfig.ABOUT.round_minutes[0])

func host_settings() -> Dictionary:
	var d := {"starting_money": money_pick.get_selected_id(), "round_minutes": playing_time()}
	if host_password.text:
		d.password = host_password.text
	return d

## Ask the local network for servers every few seconds while the menu is open.
func _process(dt: float) -> void:
	if not is_visible_in_tree():
		return
	if finder == null:
		finder = PacketPeerUDP.new()
		finder.set_broadcast_enabled(true)
		finder.bind(0)
	next_search -= dt
	if next_search <= 0.0:
		next_search = 3.0
		var ask := Defs.LAN_ASK.to_ascii_buffer()
		ask.resize(512)
		for to: String in ["255.255.255.255", "127.0.0.1"]:
			finder.set_dest_address(to, Defs.LAN_PORT)
			finder.put_packet(ask)
		for a: String in found.keys():
			if Time.get_ticks_msec() - found[a].at > 10000:
				found.erase(a)
				_list()
	while finder.get_available_packet_count() > 0:
		var said: Variant = JSON.parse_string(finder.get_packet().get_string_from_utf8())
		if said is Dictionary and said.has_all(["name", "port", "map", "players", "places", "locked", "protocol"]):
			var a := "%s:%d" % [finder.get_packet_ip(), int(said.port)]
			said.at = Time.get_ticks_msec()
			var same := false
			for b: String in found:         # the same server may answer on two addresses of this PC
				if b != a and b.get_slice(":", 1) == a.get_slice(":", 1) and (b.begins_with("127.") or a.begins_with("127.")) and found[b].name == said.name:
					same = true
			if not same:
				found[a] = said
				_list()

func _list() -> void:
	for c in servers.get_children():
		c.queue_free()
	var shown := 0
	for a: String in found:
		var s: Dictionary = found[a]
		var text := "%s   %s   %d/%d%s" % [str(s.name).left(28), str(s.map).capitalize(), int(s.players), int(s.places), "   password" if s.locked else ""]
		if int(s.protocol) != Defs.PROTOCOL:
			text += "   network version %d, yours is %d" % [int(s.protocol), Defs.PROTOCOL]
		_server(text, a)
		shown += 1
	for r: Array in settings.get_value("server", "recent", []):
		if shown < 3 and not found.has(r[0]):
			_server("%s   %s" % [r[1], r[0]], r[0])
			shown += 1
	if shown == 0:
		servers.add_child(Style.label("Looking for servers on your network...", 15, Color(Style.INK, 0.6)))

func _server(text: String, a: String) -> void:
	var b := Style.button(text, 490, func() -> void:
		address.text = a
		_go(a))
	b.custom_minimum_size.y = 34
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_font_size_override("font_size", 14)
	servers.add_child(b)

func remember(a: String, title: String) -> void:
	if a.begins_with("127."):
		return
	var list: Array = settings.get_value("server", "recent", []).filter(func(r: Array) -> bool: return r[0] != a)
	list.push_front([a, title.left(28)])
	settings.set_value("server", "recent", list.slice(0, 5))
	_save()

func _go(a: String) -> void:
	_save()
	join.emit(a if a.strip_edges() != "" else "127.0.0.1", password.text)

func _save() -> void:
	for k: String in choice:
		settings.set_value("player", k, choice[k])
	settings.set_value("server", "address", address.text)
	minutes.text = str(playing_time())
	settings.set_value("server", "minutes", playing_time())
	settings.save("user://settings.cfg")

func say(text: String) -> void:
	message.text = text

func _pick_team(i: int) -> void:
	choice.team = i
	for k in 3:
		team_buttons[k].set_pressed_no_signal(k == i)

func _pick_tank(i: int) -> void:
	choice.tank = i
	for k in tank_buttons.size():
		tank_buttons[k].set_pressed_no_signal(k == i)

func _card(i: int) -> Button:
	var t := Defs.tank(i)
	var b := Style.button("", 262, func() -> void: _pick_tank(i))
	b.toggle_mode = true
	b.custom_minimum_size.y = 194
	b.size_flags_horizontal = SIZE_EXPAND_FILL
	var v := VBoxContainer.new()
	v.set_anchors_and_offsets_preset(PRESET_FULL_RECT, PRESET_MODE_MINSIZE, 12)
	v.mouse_filter = MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", 2)
	b.add_child(v)
	v.add_child(Style.label(t.name, 21))
	v.add_child(Style.label(t.role, 14, Color(Style.INK, 0.7)))
	for line: Array in [["Speed", "%d km/h" % t.speed_kmh[0]], ["Armor", "%d / %d / %d mm" % [t.armor.front, t.armor.side, t.armor.rear]], ["Pierces", "%d mm at 100 m" % t.pen[0]], ["Reload", "%s s" % str(t.reload_s)], ["Sight", "%d m, zoom %dx" % [t.sight_m, t.zoom]]]:
		var r := Style.row(v, 0)
		r.mouse_filter = MOUSE_FILTER_IGNORE
		var a := Style.label(line[0], 14, Color(Style.INK, 0.6))
		a.custom_minimum_size.x = 70
		r.add_child(a)
		r.add_child(Style.label(line[1], 14))
	tank_buttons.append(b)
	return b
