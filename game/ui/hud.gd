class_name Hud
extends Control
## Everything drawn over the battlefield.

var game: Node
var paused := false
var feed: Array = []                # [text, colour, time left]
var center := ["", Color.WHITE, 0.0]
var pings: Array = []               # heard shots on the map: [pos, time left]
var map_image: ImageTexture
var font: Font
var pause_box: Control
const STATE := [Color(0.62, 0.72, 0.52), Color(0.95, 0.72, 0.2), Color(0.88, 0.2, 0.15)]
const RED := Color(0.93, 0.33, 0.27)
const BLUE := Color(0.38, 0.6, 1.0)
const INK := Color(0.93, 0.92, 0.86)
const PANEL := Color(0.07, 0.08, 0.06, 0.72)

func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	font = ThemeDB.fallback_font
	_make_map()
	pause_box = PanelContainer.new()
	pause_box.visible = false
	pause_box.set_anchors_preset(PRESET_CENTER)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	pause_box.add_child(v)
	for item: Array in [["Back to the battle", toggle_pause], ["Leave the server", func() -> void: game._leave("You left the server.")], ["Quit the game", func() -> void: get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST); get_tree().quit()]]:
		var b := Button.new()
		b.text = item[0]
		b.custom_minimum_size = Vector2(260, 44)
		b.pressed.connect(item[1])
		v.add_child(b)
	add_child(pause_box)

func toggle_pause() -> void:
	paused = not paused
	pause_box.visible = paused
	pause_box.position = (size - pause_box.size) * 0.5

func _make_map() -> void:
	var t: Terrain = game.client.terrain
	var tones := [Color(0.62, 0.57, 0.46), Color(0.36, 0.42, 0.25), Color(0.36, 0.29, 0.2), Color(0.35, 0.47, 0.5), Color(0.14, 0.27, 0.36), Color(0.72, 0.63, 0.45), Color(0.78, 0.8, 0.82), Color(0.6, 0.72, 0.8), Color(0.46, 0.43, 0.39)]
	var im := Image.create(257, 257, false, Image.FORMAT_RGB8)
	for y in 257:
		for x in 257:
			var o := y * 2 * Terrain.N + x * 2
			var c: Color = tones[t.ground[o]]
			if t.trees[o]:
				c = Color(0.16, 0.24, 0.12)
			if x < 256 and y < 256:
				c *= clampf(1.0 + (t.heights[o + 2] - t.heights[o]) / t.cell * 0.9, 0.55, 1.4)
			im.set_pixel(x, y, c)
	for b in t.buildings:
		var p: Vector2 = b.pos / t.size * 257.0
		im.fill_rect(Rect2i(Vector2i(p) - Vector2i.ONE, Vector2i(3, 3)), Color(0.3, 0.17, 0.13))
	map_image = ImageTexture.create_from_image(im)

func say(text: String, color := INK) -> void:
	feed.append([text, color, 6.0])
	if feed.size() > 6:
		feed.pop_front()

func _center(text: String, color: Color, time := 1.8) -> void:
	center = [text, color, time]

func heard(at: Vector3) -> void:
	pings.append([at, 2.5])

func hit(d: Dictionary) -> void:
	if not d.has("parts"):
		return
	var names: PackedStringArray = []
	for p: int in d.parts:
		names.append(Defs.PART_NAMES[p].to_lower())
	var parts := ", ".join(names)
	if d.mine:
		match d.result:
			Defs.HIT_PIERCED: _center("PIERCED" + ("  -  " + parts if parts else ""), Color(1, 0.75, 0.3))
			Defs.HIT_RICOCHET: _center("RICOCHET", Color(0.75, 0.78, 0.8))
			Defs.HIT_STOPPED: _center("NO PENETRATION" + ("  -  " + parts if parts else ""), Color(0.75, 0.78, 0.8))
			Defs.HIT_OUTSIDE: _center("HIT  -  " + parts, Color(1, 0.88, 0.55))
	else:
		match d.result:
			Defs.HIT_RICOCHET: say("A shell bounced off your armor")
			Defs.HIT_STOPPED: say("Your armor stopped a shell")
			_: say("You were hit" + (": " + parts if parts else ""), RED)

func lost(d: Dictionary) -> void:
	var r: Dictionary = game.client.roster
	var who: String = r.get(d.id, {}).get("name", "A tank")
	var by: String = r.get(d.by, {}).get("name", "")
	var c := RED if r.get(d.id, {}).get("team", 0) == 0 else BLUE
	say("%s: %s%s" % [who, d.why, " (hit by %s)" % by if by else ""], c)
	if d.id == game.client.my_id:
		_center("YOUR TANK IS LOST", RED, 5.0)

func _process(dt: float) -> void:
	for f: Array in feed.duplicate():
		f[2] -= dt
		if f[2] <= 0:
			feed.erase(f)
	for p: Array in pings.duplicate():
		p[1] -= dt
		if p[1] <= 0:
			pings.erase(p)
	center[2] = maxf(0, center[2] - dt)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if paused or not game.client or not game.client.active else Input.MOUSE_MODE_HIDDEN
	queue_redraw()

func _exit_tree() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _text(at: Vector2, s: String, size_px: int, c := INK, align := HORIZONTAL_ALIGNMENT_LEFT, width := -1.0) -> void:
	draw_string_outline(font, at, s, align, width, size_px, 4, Color(0, 0, 0, 0.55))
	draw_string(font, at, s, align, width, size_px, c)

func _draw() -> void:
	if game.client == null:
		return
	var c: GameClient = game.client
	if not c.active:
		_text(Vector2(0, size.y * 0.5), "All 40 places are taken. You are in the queue and will join when one is free.", 24, INK, HORIZONTAL_ALIGNMENT_CENTER, size.x)
		return
	var me := c.me
	_names()
	if me.alive:
		_aim_marks(me)
	_tank_panel(me)
	_shells(me)
	_map(c)
	_score(c)
	var y := 40.0
	for f: Array in feed:
		_text(Vector2(24, y), f[0], 17, Color(f[1], minf(1, f[2])))
		y += 24
	if center[2] > 0:
		_text(Vector2(0, size.y * 0.3), center[0], 30, Color(center[1], minf(1, center[2] * 2)), HORIZONTAL_ALIGNMENT_CENTER, size.x)
	if not me.alive:
		_text(Vector2(0, size.y * 0.36), "A new tank is on its way", 20, INK, HORIZONTAL_ALIGNMENT_CENTER, size.x)
	elif me.fire_time >= 0:
		_text(Vector2(0, size.y * 0.2), "YOUR TANK IS ON FIRE  %d s" % ceili(me.fire_time), 26, Color(1, 0.5, 0.15), HORIZONTAL_ALIGNMENT_CENTER, size.x)
	elif me.part(Defs.ENGINE) == Defs.BROKEN or me.part(Defs.GUN) == Defs.BROKEN or me.part(Defs.TRACK_L) == Defs.BROKEN or me.part(Defs.TRACK_R) == Defs.BROKEN:
		_text(Vector2(0, size.y - 24), "Backspace: give up this tank and get a new one", 16, Color(INK, 0.8), HORIZONTAL_ALIGNMENT_CENTER, size.x)
	if Input.is_physical_key_pressed(KEY_TAB):
		_scoreboard(c)

func _names() -> void:
	for id: int in game.views:
		if id == game.client.my_id or not game.client.remotes.has(id):
			continue
		var s: TankSim = game.client.remotes[id].sim
		var at: Vector3 = s.pos + Vector3.UP * 4.2
		if not s.alive or game.camera.is_position_behind(at):
			continue
		var p: Vector2 = game.camera.unproject_position(at)
		if not Rect2(Vector2.ZERO, size).grow(60).has_point(p):
			continue
		var col := RED if s.team == 0 else BLUE
		_mark(p + Vector2(0, 2), s.team, 5, col)
		_text(p + Vector2(-100, -8), s.name, 14, col, HORIZONTAL_ALIGNMENT_CENTER, 200)

## Red is a diamond and Blue a circle, so the teams differ by shape as well as color.
func _mark(p: Vector2, team: int, r: float, col: Color) -> void:
	if team == 0:
		draw_colored_polygon(PackedVector2Array([p + Vector2(0, -r * 1.25), p + Vector2(r * 1.25, 0), p + Vector2(0, r * 1.25), p + Vector2(-r * 1.25, 0)]), col)
	else:
		draw_circle(p, r, col)

func _aim_marks(me: TankSim) -> void:
	var mouse := get_viewport().get_mouse_position()
	var ready := me.reload <= 0.0 and me.shells[me.shell_type] > 0 and me.part(Defs.GUN) != Defs.BROKEN
	var col := INK if ready else Color(0.95, 0.6, 0.3)
	draw_arc(mouse, 13, 0, TAU, 32, Color(0, 0, 0, 0.5), 4, true)
	draw_arc(mouse, 13, 0, TAU, 32, col, 1.8, true)
	draw_circle(mouse, 1.8, col)
	if me.reload > 0:
		var k := 1.0 - me.reload / me.reload_time()
		draw_arc(mouse, 20, -PI / 2, -PI / 2 + TAU * k, 40, Color(0.95, 0.6, 0.3), 3, true)
	# where the gun really points: follow the shell's path to about the aimed distance
	var p := me.muzzle()
	var v: Vector3 = me.gun_dir() * float(me.spec.muzzle_ms)
	var far: float = maxf(20.0, p.distance_to(game.aim_point))
	var end := p
	var gone := 0.0
	while gone < far:
		var leg := minf(20.0, far - gone)
		var t := leg / v.length()
		var q := end + v * t + Vector3.DOWN * 0.5 * Defs.GRAVITY * t * t
		v += Vector3.DOWN * Defs.GRAVITY * t
		var h: Vector3 = game.client.terrain.raycast(end, q)
		if h != Vector3.INF:
			end = h
			break
		end = q
		gone += leg
	if not game.camera.is_position_behind(end):
		var g: Vector2 = game.camera.unproject_position(end)
		for d: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
			draw_line(g + d * 5, g + d * 12, Color(0, 0, 0, 0.5), 4)
			draw_line(g + d * 5, g + d * 12, Color(0.55, 0.95, 0.5), 2)

func _tank_panel(me: TankSim) -> void:
	var o := Vector2(24, size.y - 262)
	draw_rect(Rect2(o, Vector2(330, 238)), PANEL)
	_text(o + Vector2(14, 26), "%s  -  %s" % [me.spec.name, me.spec.role], 17)
	_text(o + Vector2(14, 224), "%d km/h" % roundi(absf(me.speed()) * 3.6), 20)
	# plan view of the tank
	var c := o + Vector2(82, 122)
	var st := func(p: int) -> Color: return STATE[me.part(p)]
	draw_rect(Rect2(c + Vector2(-42, -62), Vector2(15, 124)), st.call(Defs.TRACK_L))
	draw_rect(Rect2(c + Vector2(27, -62), Vector2(15, 124)), st.call(Defs.TRACK_R))
	draw_rect(Rect2(c + Vector2(-24, -58), Vector2(48, 116)), Color(0.2, 0.22, 0.17))
	draw_rect(Rect2(c + Vector2(-18, 24), Vector2(36, 28)), st.call(Defs.ENGINE))
	draw_rect(Rect2(c + Vector2(10, 4), Vector2(11, 16)), st.call(Defs.FUEL))
	draw_rect(Rect2(c + Vector2(-21, -16), Vector2(12, 20)), st.call(Defs.AMMO))
	draw_set_transform(c + Vector2(0, -4), -me.turret)
	draw_circle(Vector2.ZERO, 19, Color(0.12, 0.13, 0.1))
	draw_arc(Vector2.ZERO, 19, 0, TAU, 40, st.call(Defs.RING), 4, true)
	draw_rect(Rect2(-3.5, -72, 7, 62), st.call(Defs.GUN))
	draw_rect(Rect2(6, -28, 3, 14), st.call(Defs.MG))
	draw_circle(Vector2(7, -3), 4.5, st.call(Defs.OPTICS))
	draw_set_transform(Vector2.ZERO)
	for i in Defs.PARTS:
		var y := o.y + 56 + i * 20
		draw_circle(Vector2(o.x + 172, y - 5), 4.5, STATE[me.part(i)])
		var state: String = ["", " damaged", " BROKEN"][me.part(i)]
		_text(Vector2(o.x + 184, y), Defs.PART_NAMES[i] + state, 13, STATE[me.part(i)] if me.part(i) > 0 else Color(INK, 0.75))

func _shells(me: TankSim) -> void:
	var w := 176.0
	var o := Vector2(size.x * 0.5 - w * 1.5 - 8, size.y - 84)
	for i in 3:
		var r := Rect2(o + Vector2(i * (w + 8), 0), Vector2(w, 46))
		var on := me.shell_type == i
		draw_rect(r, Color(0.32, 0.33, 0.2, 0.85) if on else PANEL)
		var col := INK if me.shells[i] > 0 else Color(INK, 0.35)
		_text(r.position + Vector2(10, 29), "%d  %s" % [i + 1, Defs.SHELL_NAMES[i]], 14, col)
		_text(r.position + Vector2(0, 31), str(me.shells[i]), 21, col, HORIZONTAL_ALIGNMENT_RIGHT, w - 10)
		if on and me.reload > 0:
			draw_rect(Rect2(r.position + Vector2(0, 42), Vector2(w * (1.0 - me.reload / me.reload_time()), 4)), Color(0.95, 0.6, 0.3))

func _map(c: GameClient) -> void:
	var s := 238.0
	var o := size - Vector2(s + 24, s + 24)
	var k := s / c.terrain.size
	draw_rect(Rect2(o - Vector2(3, 3), Vector2(s + 6, s + 6)), PANEL)
	draw_texture_rect(map_image, Rect2(o, Vector2(s, s)), false)
	var at := func(p: Vector3) -> Vector2: return o + Vector2(p.x, p.z) * k
	var me: Vector2 = at.call(c.me.pos)
	if c.me.alive:
		var pts := PackedVector2Array()
		for i in 49:
			pts.append((me + Vector2.from_angle(TAU * i / 48) * c.me.sight() * k).clamp(o, o + Vector2(s, s)))
		draw_polyline(pts, Color(1, 1, 1, 0.55), 1.2, true)
	for p: Array in pings:
		draw_arc(at.call(p[0]), 5 + 8 * (1 - p[1] / 2.5), 0, TAU, 20, Color(1, 0.8, 0.3, p[1] / 2.5), 2, true)
	for r: GameClient.Remote in c.remotes.values():
		if r.sim.alive:
			_mark(at.call(r.sim.pos), r.sim.team, 3.6, RED if r.sim.team == 0 else BLUE)
	draw_set_transform(me, -c.me.yaw)
	draw_colored_polygon(PackedVector2Array([Vector2(0, -11), Vector2(8, 9), Vector2(0, 5), Vector2(-8, 9)]), Color(0, 0, 0, 0.75))
	draw_colored_polygon(PackedVector2Array([Vector2(0, -8), Vector2(5.5, 6), Vector2(0, 3), Vector2(-5.5, 6)]), Color.WHITE)
	draw_set_transform(Vector2.ZERO)

func _score(c: GameClient) -> void:
	var n := [0, 0]
	var k := [0, 0]
	for r: Dictionary in c.roster.values():
		n[r.team] += int(r.active)
		k[r.team] += r.kills
	var x := size.x * 0.5
	draw_rect(Rect2(x - 190, 10, 380, 38), PANEL)
	_mark(Vector2(x - 170, 29), 0, 5, RED)
	_text(Vector2(x - 154, 35), "Red  %d in play" % n[0], 15, RED)
	_mark(Vector2(x + 170, 29), 1, 5, BLUE)
	_text(Vector2(x, 35), "Blue  %d in play" % n[1], 15, BLUE, HORIZONTAL_ALIGNMENT_RIGHT, 156)
	_text(Vector2(x - 60, 37), "%d : %d" % k, 21, INK, HORIZONTAL_ALIGNMENT_CENTER, 120)

func _scoreboard(c: GameClient) -> void:
	var o := Vector2(size.x * 0.5 - 420, 80)
	draw_rect(Rect2(o, Vector2(840, 600)), Color(0.05, 0.06, 0.045, 0.9))
	_text(o + Vector2(20, 34), "%s  -  %s" % [c.server_name, c.terrain.info.name], 20)
	var rtt := c.peer.get_peer(1).get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME) if c.peer.get_peer(1) else 0.0
	_text(o + Vector2(0, 34), "ping %d ms" % rtt, 16, INK, HORIZONTAL_ALIGNMENT_RIGHT, 820)
	for team in 2:
		var list := c.roster.values().filter(func(r: Dictionary) -> bool: return r.team == team)
		list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.kills > b.kills)
		var x := o.x + 20 + team * 410
		_text(Vector2(x, o.y + 72), ["Red", "Blue"][team], 18, [RED, BLUE][team])
		_text(Vector2(x + 190, o.y + 72), "tank", 13, Color(INK, 0.6))
		_text(Vector2(x + 290, o.y + 72), "won  lost", 13, Color(INK, 0.6))
		for i in mini(list.size(), 20):
			var y := o.y + 98 + i * 24
			_text(Vector2(x, y), list[i].name, 15, Color.WHITE if list[i].name == c.me.name else INK)
			_text(Vector2(x + 190, y), Defs.tank(list[i].kind).name, 14, Color(INK, 0.75))
			_text(Vector2(x + 296, y), "%d" % list[i].kills, 15)
			_text(Vector2(x + 340, y), "%d" % list[i].losses, 15)
