class_name Hud
extends Control
## Everything drawn over the battlefield, plus the shop, chat and pause screens.

var game: Node
var paused := false
var feed: Array = []                # [text, colour, time left]
var talk: Array = []                # chat lines: [name, colour, text, time left]
var center := ["", Color.WHITE, 0.0]
var pay_text := ["", Color.WHITE, 0.0]
var pings: Array = []               # heard shots on the map: [pos, time left]
var spots: Array = []               # enemies teammates see, roughly: [Vector2, time left]
var ghosts: Dictionary = {}         # id -> [pos, team, time left]: where an enemy was last seen
var hit_mark := 0.0
var head_mark := false              # the last hit was in the head
var pains: Array = []               # where the player was hurt from: [direction, time left]
var hurt_flash := 0.0
var weapon_shown := 0.0             # time left to show the weapon bar brightly
var last_weapon := 1
var clear_view := {}                # id -> [time of the check, nothing in between]
var map_image: ImageTexture
var picture: TankPicture
var font: Font
var shop: Shop
var pause_box: PanelContainer
var options: Options
var help: Help
var chat_box: LineEdit
var chat_team := false
const STATE := [Style.GOOD, Style.WARN, Style.BAD]
const INK := Style.INK
const PANEL := Style.PANEL

func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	theme = Style.theme()
	font = ThemeDB.fallback_font
	_make_map()
	var map := MiniMap.new()
	map.hud = self
	add_child(map)
	picture = TankPicture.new()
	add_child(picture)
	shop = Shop.new()
	shop.client = game.client
	shop.visible = false
	add_child(shop)
	pause_box = PanelContainer.new()
	pause_box.visible = false
	add_child(pause_box)
	_fill_pause()
	options = Options.new()
	options.settings = game.settings
	options.visible = false
	add_child(options)
	help = Help.new()
	help.visible = false
	add_child(help)
	chat_box = LineEdit.new()
	chat_box.max_length = 120
	chat_box.visible = false
	chat_box.keep_editing_on_text_submit = false
	chat_box.text_submitted.connect(func(s: String) -> void:
		if s.strip_edges():
			game.client.ask("chat", {"text": s, "team": chat_team})
		close_chat())
	add_child(chat_box)
	round_changed(game.client.round_info)

func _fill_pause() -> void:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	pause_box.add_child(v)
	v.add_child(Style.button("Back to the battle", 380, toggle_pause))
	v.add_child(Style.label("Tank for the next spawn", 15, Color(INK, 0.7)))
	var tanks := Style.row(v, 6)
	for i in Defs.TANK_IDS.size():
		var b := Style.button(Defs.tank(i).name, 90, func() -> void: game.client.ask("tank", {"kind": i}); toggle_pause())
		b.disabled = not Defs.TANK_IDS[i] in game.client.allowed
		tanks.add_child(b)
	v.add_child(Style.label("Team", 15, Color(INK, 0.7)))
	var teams := Style.row(v, 6)
	for i in 3:
		teams.add_child(Style.button(["Red", "Blue", "Watch"][i], 122, func() -> void: game.client.ask("team", {"team": i}); toggle_pause()))
	v.add_child(Style.button("How to destroy a tank with one shell", 380, func() -> void: toggle_pause(); toggle_help()))
	v.add_child(Style.button("Settings", 380, func() -> void: toggle_pause(); options.visible = true))
	v.add_child(Style.button("Leave the server", 380, func() -> void: game._leave("You left the server.")))
	v.add_child(Style.button("Quit the game", 380, func() -> void: get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST); get_tree().quit()))

func toggle_pause() -> void:
	paused = not paused
	pause_box.visible = paused

func typing() -> bool:
	return chat_box.visible

## A window is open, so the mouse belongs to it and not to the gun.
func modal() -> bool:
	return paused or shop.visible or options.visible or help.visible or chat_box.visible

func escape() -> void:
	if shop.visible or options.visible or help.visible:
		shop.visible = false
		help.visible = false
		options.visible = false
	elif chat_box.visible:
		close_chat()
	else:
		toggle_pause()

func toggle_help() -> void:
	if help.visible:
		help.visible = false
	elif not modal():
		help.open(game.client.me.spec if game.client.me.spec else Defs.tank(1))

func can_shop() -> bool:
	return game.client.living and game.client.rig.inside and game.client.round_info.phase == Defs.BUY

func toggle_shop() -> void:
	if shop.visible:
		shop.visible = false
	elif can_shop():
		shop.visible = true
		shop.refresh()
	else:
		say("The shop opens only in the buy phase.")

func open_chat(team: bool) -> void:
	chat_team = team
	chat_box.placeholder_text = "To your team" if team else "To everyone"
	chat_box.visible = true
	chat_box.text = ""
	chat_box.grab_focus.call_deferred()
	get_viewport().set_input_as_handled()

func close_chat() -> void:
	chat_box.visible = false
	chat_box.release_focus()

func chat(d: Dictionary) -> void:
	talk.append([("(team) " if d.only else "") + d.name, Style.team(d.team), d.text, 12.0])
	if talk.size() > 8:
		talk.pop_front()

func own_changed() -> void:
	if shop.visible:
		shop.refresh()

func round_changed(d: Dictionary) -> void:
	match int(d.phase):
		Defs.WARMUP:
			shop.visible = false
		Defs.BUY:
			if not game.bot:
				(func() -> void:
					if can_shop():
						shop.visible = true
						shop.refresh()).call_deferred()
			ghosts.clear()
			spots.clear()
		Defs.ROUND:
			shop.visible = false
			_center("Destroy the enemy team", INK, 2.5)
		Defs.ROUND_END:
			var w: int = d.winner
			_center("%s\n%s" % ["Round drawn" if w < 0 else Defs.TEAMS[w] + " wins the round", d.why], INK if w < 0 else Style.team(w), 7.0)

func paid(d: Dictionary) -> void:
	pay_text = ["%s%s  %s" % ["+" if d.amount > 0 else "", Style.money(d.amount), d.why], Style.GOLD if d.amount > 0 else Style.BAD, 4.0]

func intel(d: Dictionary) -> void:
	for p: Vector2 in d.spots:
		spots.append([p, 1.4])
	for p: Vector2 in d.noises:
		pings.append([Vector3(p.x, 0, p.y), 1.5])

func mark_hit(head := false) -> void:
	hit_mark = 0.3 if head else 0.2
	head_mark = head

func hurt(dir: Vector3) -> void:
	pains.append([dir, 1.6])
	hurt_flash = 0.35

func keys_shown() -> bool:
	return game.settings.get_value("player", "show_keys", true)

func show_keys(on: bool) -> void:
	game.settings.set_value("player", "show_keys", on)
	game.settings.save(game.SETTINGS)

func killed(d: Dictionary) -> void:
	var r: Dictionary = game.client.roster
	var by: String = r.get(d.by, {}).get("name", "")
	say("%s was killed on foot: %s%s" % [r.get(d.id, {}).get("name", "A driver"), d.why, " (%s)" % by if by and d.by != d.id else ""], Style.team(r.get(d.id, {}).get("team", 0)))
	var ours: int = r.get(d.by, {}).get("team", 0)
	var theirs: int = r.get(d.id, {}).get("team", 1)
	if d.by == game.client.my_id and d.id != d.by:
		_center("Enemy driver killed" if ours != theirs else "You killed a teammate", Style.GOLD if ours != theirs else Style.BAD)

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
	feed.append([text, color, 7.0])
	if feed.size() > 7:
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
		hit_mark = 0.25
		head_mark = false
		match int(d.result):
			Defs.HIT_PIERCED: _center("Pierced" + (": " + parts if parts else ""), Style.GOLD)
			Defs.HIT_RICOCHET: _center("Ricochet", Color(0.75, 0.78, 0.8))
			Defs.HIT_STOPPED: _center("Did not pierce" + (": " + parts if parts else ""), Color(0.75, 0.78, 0.8))
			Defs.HIT_OUTSIDE: _center("Hit" + (": " + parts if parts else ""), Color(1, 0.88, 0.55))
	else:
		match int(d.result):
			Defs.HIT_RICOCHET: say("A shell bounced off your armor")
			Defs.HIT_STOPPED: say("Your armor stopped a shell")
			_: say("You were hit" + (": " + parts if parts else ""), Style.BAD)

func lost(d: Dictionary) -> void:
	var r: Dictionary = game.client.roster
	var by: String = r.get(d.by, {}).get("name", "")
	say("%s: %s%s" % [r.get(d.id, {}).get("name", "A tank"), d.why, " (hit by %s)" % by if by and d.by != d.id else ""], Style.team(r.get(d.id, {}).get("team", 0)))
	if d.by == game.client.my_id and d.id != d.by:
		_center("Tank destroyed", Style.GOLD, 2.5)

static func _age(list: Array, dt: float) -> void:
	for f: Array in list.duplicate():
		f[-1] -= dt
		if f[-1] <= 0:
			list.erase(f)

func _process(dt: float) -> void:
	_age(feed, dt)
	_age(talk, dt)
	_age(pings, dt)
	_age(spots, dt)
	_age(pains, dt)
	hurt_flash = maxf(0, hurt_flash - dt)
	weapon_shown = maxf(0, weapon_shown - dt)
	center[2] = maxf(0, center[2] - dt)
	pay_text[2] = maxf(0, pay_text[2] - dt)
	hit_mark = maxf(0, hit_mark - dt)
	var c: GameClient = game.client
	if c == null:
		return
	for r: GameClient.Remote in c.remotes.values():
		if r.sim.alive and r.sim.team != c.view_team():
			ghosts[r.id] = [r.sim.pos, r.sim.team, 5.0]
	for id: int in ghosts.keys():
		if not c.remotes.has(id) or not c.remotes[id].sim.alive:
			ghosts[id][2] -= dt
			if ghosts[id][2] <= 0 or (c.remotes.has(id) and not c.remotes[id].sim.alive):
				ghosts.erase(id)
	if shop.visible and not can_shop():
		shop.visible = false
	for b: Control in [shop, pause_box, options, help]:
		if b.visible:
			b.position = ((size - b.size) * 0.5).max(Vector2.ZERO)
	chat_box.position = Vector2(24, size.y - 352)
	chat_box.size = Vector2(420, 40)
	var want := Input.MOUSE_MODE_VISIBLE
	if not modal() and c.living:
		want = Input.MOUSE_MODE_CAPTURED if game.sighting or game.first() else Input.MOUSE_MODE_HIDDEN
	if Input.mouse_mode != want:
		Input.mouse_mode = want
	queue_redraw()

func _exit_tree() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _text(at: Vector2, s: String, size_px: int, c := INK, align := HORIZONTAL_ALIGNMENT_LEFT, width := -1.0) -> void:
	draw_string_outline(font, at, s, align, width, size_px, 5, Color(0, 0, 0, 0.6 * c.a))
	draw_string(font, at, s, align, width, size_px, c)

func _mid(y: float, s: String, px: int, c := INK) -> void:
	_text(Vector2(0, y), s, px, c, HORIZONTAL_ALIGNMENT_CENTER, size.x)

func _draw() -> void:
	var c: GameClient = game.client
	if c == null or not c.ready_to_show:
		return
	var me := c.me
	_names()
	if c.living and c.rig.inside:
		if game.sighting:
			_sight_frame()
		if not modal():
			_aim_marks(me)
		_tank_panel(me)
		_shells(me)
	elif c.living:
		_on_foot(c)
	elif game.death_left <= 0.0:
		_watching(c)
	if game.death_left > 0.0:
		_death(c)
	_score(c)
	_money(c)
	_controls(c)
	var y := 40.0
	for f: Array in feed:
		_text(Vector2(24, y), f[0], 16, Color(f[1], minf(1, f[2])))
		y += 23
	y = size.y - 367 - talk.size() * 23
	for t: Array in talk:
		var a := minf(1, t[3])
		_text(Vector2(24, y), t[0] + ":", 16, Color(t[1], a))
		_text(Vector2(32 + font.get_string_size(t[0] + ":", HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x, y), t[2], 16, Color(INK, a))
		y += 23
	if center[2] > 0 and not shop.visible:
		var line := 0
		for s: String in center[0].split("\n"):
			_mid(size.y * 0.27 + line * 34, s, 32 if line == 0 else 20, Color(center[1], minf(1, center[2] * 2)))
			line += 1
	if pay_text[2] > 0:
		_mid(size.y * 0.36, pay_text[0], 18, Color(pay_text[1], minf(1, pay_text[2])))
	_hints(c, me)
	if (Keys.down("scores") and not typing()) or c.round_info.phase == Defs.MATCH_END:
		_scoreboard(c)

func _hints(c: GameClient, me: TankSim) -> void:
	var info := c.round_info
	if info.phase == Defs.WARMUP:
		_mid(size.y * 0.16, "Warm-up. The match starts when both teams have players.", 19, Style.GOLD)
	elif info.phase == Defs.BUY and c.living and not shop.visible:
		_mid(size.y * 0.16, "%s: shop. Guns are safe until the round starts." % Keys.title("shop"), 18, Style.GOLD)
	if not c.living:
		return
	var y := size.y - 104
	if me.alive and me.fire_time >= 0:
		_mid(size.y * 0.2, "Your tank is on fire: %d s" % ceili(me.fire_time), 26, Color(1, 0.55, 0.2))
		if c.rig.inside:
			_mid(size.y * 0.2 + 28, "%s: extinguisher" % Keys.title("douse") if c.own.douse > 0 else "Stop and hold %s to bail out" % Keys.title("use"), 18)
	elif c.rig.inside and info.phase == Defs.ROUND:
		for p in Defs.PARTS:
			if me.part(p) == Defs.BROKEN:
				_mid(y, "Hold %s while standing still to climb out, then hold %s beside the broken part" % [Keys.title("use"), Keys.title("repair")], 16, Color(INK, 0.85))
				break
	if c.rig.use_time > 0.05:
		_ring(size * 0.5 + Vector2(0, 90), c.rig.use_time / Defs.SWITCH_S, "Climbing out" if c.rig.inside else "Climbing in")

func _ring(at: Vector2, k: float, text: String) -> void:
	draw_arc(at, 26, 0, TAU, 48, Color(0, 0, 0, 0.5), 9, true)
	draw_arc(at, 26, -PI / 2, -PI / 2 + TAU * clampf(k, 0, 1), 48, Style.GOLD, 6, true)
	_text(at + Vector2(-150, 54), text, 16, INK, HORIZONTAL_ALIGNMENT_CENTER, 300)

func _on_foot(c: GameClient) -> void:
	var man := c.rig.driver
	if hurt_flash > 0.0:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.7, 0.05, 0.03, hurt_flash * 0.7))
	var o := Vector2(24, size.y - 80)
	draw_rect(Rect2(o, Vector2(230, 56)), PANEL)
	var col := INK if man.health > 50 else (Style.WARN if man.health > 25 else Style.BAD)
	draw_rect(Rect2(o + Vector2(17, 16), Vector2(7, 23)), col)
	draw_rect(Rect2(o + Vector2(9, 24), Vector2(23, 7)), col)
	_text(o + Vector2(42, 40), str(ceili(man.health)), 32, col)
	_text(o + Vector2(108, 22), ["Standing", "Crouching", "Lying down"][man.stance], 13, Color(INK, 0.7))
	draw_rect(Rect2(o + Vector2(108, 32), Vector2(108, 9)), Color(0, 0, 0, 0.5))
	draw_rect(Rect2(o + Vector2(108, 32), Vector2(108 * man.health / 100.0, 9)), col)
	if game.weapon != last_weapon:
		last_weapon = game.weapon
		weapon_shown = 2.0
	for i in 2:                           # both weapons, never empty
		var r := Rect2(size.x * 0.5 - 176 + i * 180, size.y - 74, 172, 46)
		var on: bool = game.weapon == i + 1
		draw_rect(r, Color(0.32, 0.33, 0.2, 0.85) if on else PANEL)
		_text(r.position + Vector2(10, 29), "%s  %s" % [Keys.title("weapon%d" % (i + 1)), ["Pistol", "Grenade"][i]], 15, INK if on else Color(INK, 0.6))
		_text(r.position + Vector2(0, 31), "no limit", 12, Color(INK, 0.55), HORIZONTAL_ALIGNMENT_RIGHT, 162)
	_foot_marks(man)
	var tanks: Array = [c.me] if c.me.alive else []
	for t: TankSim in tanks:
		if t.pos.distance_to(man.pos) > 40.0:
			continue
		for p in Defs.PARTS:
			if t.part(p) == Defs.OK:
				continue
			var at := t.part_place(p) + Vector3.UP * 1.2
			if not game.camera.is_position_behind(at):
				var s: Vector2 = game.camera.unproject_position(at)
				draw_circle(s, 5, STATE[t.part(p)])
				_text(s + Vector2(9, 5), Defs.PART_NAMES[p], 14, STATE[t.part(p)])
	if c.work:
		var who: String = "" if c.work[0] == c.my_id else c.roster.get(c.work[0], {}).get("name", "") + ": "
		_ring(size * 0.5 + Vector2(0, 90), c.work[2], "Repairing %s%s" % [who, Defs.PART_NAMES[c.work[1]].to_lower()])
	elif c.rig.can_enter() and c.rig.use_time < 0.05:
		_mid(size.y - 130, "Hold %s to climb in, hold %s beside a broken part to repair it" % [Keys.title("use"), Keys.title("repair")], 16, Color(INK, 0.85))
	elif not c.me.alive:
		_mid(size.y - 130, "Your tank is gone. Fight on with pistol and grenades, or help repair a teammate's tank (hold %s)." % Keys.title("repair"), 16, Color(INK, 0.85))

const REASONS := {"ammunition exploded": "The ammunition exploded", "burned out": "The tank burned out", "abandoned": "You gave up the tank", "run over": "Run over by a tank",
	"shell": "Hit by a shell", "high-explosive": "Killed by a high-explosive shell", "exploding tank": "Killed by a tank that exploded beside you",
	"machine gun": "Shot with a machine gun", "pistol": "Shot with a pistol", "pistol, head shot": "Shot in the head with a pistol", "grenade": "Killed by a grenade"}

## Who did it, in the words of the death panel: [before the name, name, after the name].
static func culprit(d: Dictionary, my_id: int, roster: Dictionary) -> Array:
	if d.by == my_id:
		return ["By yourself", "", ""]
	if not roster.has(d.by):
		return ["", "", ""]
	var where: String = "on foot" if d.foot else "in a " + Defs.tank(d.kind).name
	return ["By ", roster[d.by].name, "  %s, from %d m" % [where, roundi(d.far)]]

## For five seconds: why the tank or the crewman was lost, and by whom.
func _death(c: GameClient) -> void:
	var d: Dictionary = game.death
	var w := 600.0
	var o := Vector2((size.x - w) * 0.5, size.y - 260 if d.out else 86.0)
	draw_rect(Rect2(o, Vector2(w, 138 if d.out else 112)), Color(PANEL, 0.88))
	draw_rect(Rect2(o, Vector2(w, 4)), Style.BAD)
	_text(o + Vector2(0, 38), "Your tank was destroyed" if d.tank else "You were killed", 26, Style.BAD, HORIZONTAL_ALIGNMENT_CENTER, w)
	var why: String = REASONS.get(d.why, str(d.why).capitalize())
	if d.with:
		why += ", hit by %s %s" % ["an" if d.with[0] in "aeiou" else "a", d.with]
	_text(o + Vector2(0, 66), why, 18, INK, HORIZONTAL_ALIGNMENT_CENTER, w)
	var who := culprit(d, c.my_id, c.roster)
	var team: int = c.roster[d.by].team if who[1] else 0
	var x := o.x + (w - font.get_string_size("".join(who), HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x) * 0.5
	for i in 3:
		_text(Vector2(x, o.y + 94), who[i], 18, Style.team(team) if i == 1 else INK)
		x += font.get_string_size(who[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x
	if d.out:
		_text(o + Vector2(0, 121), "You will be back in a moment" if c.round_info.phase == Defs.WARMUP else "You are back in the next round", 14, Color(INK, 0.7), HORIZONTAL_ALIGNMENT_CENTER, w)
	draw_rect(Rect2(o + Vector2(0, 134 if d.out else 108), Vector2(w * game.death_left / game.DEATH_S, 4)), Style.GOLD)

func _watching(c: GameClient) -> void:
	var row: Dictionary = c.roster.get(c.my_id, {})
	var y := size.y - 60
	if c.roster.has(c.watch) and c.watch != c.my_id:
		_mid(y, "Watching %s.  %s: next player" % [c.roster[c.watch].name, Keys.title("fire")], 19)
	if c.spectator():
		pass
	elif row.get("line", 0) > 0:
		_mid(y + 26, "All places are taken. You are number %d in the queue." % row.line, 17, Style.GOLD)
	elif c.round_info.phase == Defs.ROUND:
		_mid(y + 26, "You are back in the next round", 16, Color(INK, 0.8))

func _names() -> void:
	var c: GameClient = game.client
	for id: int in game.views:
		var mine: bool = id == c.my_id and c.living
		if game.sighting and mine or not (mine or c.remotes.has(id)):
			continue
		var s: TankSim = c.me if mine else c.remotes[id].sim
		if s.alive and not _hidden(id, s.team, s.pos + Vector3.UP * 1.8):
			var whole: float = s.condition() / 100.0 if mine else c.remotes[id].state.get("health", 0.0)
			_tag(game.views[id].position, client_name(id), s.team, 15, s.spec.hull[2] * 0.7, 3.0, whole)
	for id: int in game.people:
		if id != c.my_id:
			var r: Dictionary = c.roster.get(id, {})
			if game.first() and r.get("team", 0) != c.view_team():
				continue                    # an enemy's name shows only under the crosshair
			_tag(game.people[id].position, r.get("name", ""), r.get("team", 0), 13, 0.3, 1.9)

## In first person a name must not give away an enemy tank behind a hill or a house.
func _hidden(id: int, team: int, at: Vector3) -> bool:
	var c: GameClient = game.client
	if not game.first() or team == c.view_team():
		return false
	var now := Time.get_ticks_msec()
	if not clear_view.has(id) or now - clear_view[id][0] > 200:
		clear_view[id] = [now, c.terrain.line_of_sight(c.rig.driver.eye(), at)]
	return not clear_view[id][1]

func client_name(id: int) -> String:
	return game.client.roster.get(id, {}).get("name", "")

## A name just above everything at `at` that is `wide` around and `tall` high, from any camera angle.
func _tag(at: Vector3, text: String, team: int, px: int, wide: float, tall: float, whole := 0.0) -> void:
	if game.camera.is_position_behind(at):
		return
	var p: Vector2 = game.camera.unproject_position(at + Vector3.UP * tall)
	for k in 8:
		p.y = minf(p.y, game.camera.unproject_position(at + Vector3(cos(k * TAU / 8) * wide, tall * 0.75, sin(k * TAU / 8) * wide)).y)
	p.y -= 7
	if Rect2(Vector2.ZERO, size).grow(60).has_point(p):
		if whole > 0.0:                    # its condition; 0 also means that an older server did not tell
			var bar := Rect2(p + Vector2(-32, -3), Vector2(64, 7))
			draw_rect(bar.grow(1), Color(0, 0, 0, 0.7))
			draw_rect(Rect2(bar.position, Vector2(bar.size.x * whole, bar.size.y)), Style.GOOD if whole > 0.6 else (Style.WARN if whole > 0.3 else Style.BAD))
			p.y -= 8
		_text(p + Vector2(-120, 0), text, px, Style.team(team), HORIZONTAL_ALIGNMENT_CENTER, 240)

## Seen from the turret hatch: only the distance, under the aim mark.
func _sight_frame() -> void:
	var far: float = game.client.me.pos.distance_to(game.aim_point)
	_text(game.aim_mark() + Vector2(-100, 64), "%d m" % roundi(far) if far < 1400.0 else "sky", 17, INK, HORIZONTAL_ALIGNMENT_CENTER, 200)
	var most: int = game.most_zoom()
	_mid(size.y - 118, "%dx" % game.zoom + ("   wheel: up to %dx" % most if most > 1 else ""), 17, Color(INK, 0.85))

func _hit_mark(at: Vector2) -> void:
	if hit_mark > 0:
		for d: Vector2 in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			draw_line(at + d * 7, at + d * 15, Color(1, 0.25, 0.15) if head_mark else Color.WHITE, 3.5 if head_mark else 2.5, true)

## On foot: the crosshair, where the pain came from, and a warning at every grenade close by.
func _foot_marks(man: DriverSim) -> void:
	for g: Array in game.fx.grenades.values():
		var at: Vector3 = g[0].pos
		if at.distance_to(man.pos) < 12.0 and not game.camera.is_position_behind(at):
			var s: Vector2 = game.camera.unproject_position(at)
			draw_arc(s, 12, 0, TAU, 24, Style.BAD, 2.5, true)
			_text(s + Vector2(-60, -18), "Grenade", 15, Style.BAD, HORIZONTAL_ALIGNMENT_CENTER, 120)
	if modal():
		return
	var mid := size * 0.5
	for p: Array in pains:                # a red arc toward the one who hurt us
		var way: Vector3 = Basis(Vector3.UP, -game.cam_yaw) * p[0]
		var turn := atan2(way.x, -way.z) - PI / 2
		draw_arc(mid, 110, turn - 0.4, turn + 0.4, 20, Color(0.9, 0.12, 0.06, minf(0.85, p[1])), 12, true)
	if game.hands.busy > 0.0:
		return
	var r: Dictionary = game.client.roster.get(game.under_mark, {})
	if r and r.team != game.client.view_team():
		_text(mid + Vector2(-150, 74), r.get("name", ""), 16, Style.team(r.get("team", 0)), HORIZONTAL_ALIGNMENT_CENTER, 300)
	if game.weapon == Hands.PISTOL:       # it opens as far as a shot may stray
		var gap: float = 3.0 + tan(man.spread(game.client.heat)) * mid.y / tan(deg_to_rad(game.camera.fov * 0.5))
		for d: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
			draw_line(mid + d * (gap - 1), mid + d * (gap + 9), Color(0, 0, 0, 0.6), 4)
			draw_line(mid + d * gap, mid + d * (gap + 8), Color(0.45, 1.0, 0.45), 2)
	else:
		draw_circle(mid, 3.5, Color(0, 0, 0, 0.6))
		draw_circle(mid, 2, Color(0.45, 1.0, 0.45))
	_hit_mark(mid)

func _aim_marks(me: TankSim) -> void:
	var mouse: Vector2 = game.aim_mark()
	var ready := me.reload <= 0.0 and me.shells[me.shell_type] > 0 and me.part(Defs.GUN) != Defs.BROKEN
	var col := INK if ready else Color(0.95, 0.6, 0.3)
	draw_arc(mouse, 13, 0, TAU, 32, Color(0, 0, 0, 0.5), 4, true)
	draw_arc(mouse, 13, 0, TAU, 32, col, 1.8, true)
	draw_circle(mouse, 1.8, col)
	if me.part(Defs.GUN) == Defs.BROKEN:
		_text(mouse + Vector2(-100, 42), "Gun broken", 15, Style.BAD, HORIZONTAL_ALIGNMENT_CENTER, 200)
	elif me.shells[0] + me.shells[1] + me.shells[2] == 0:
		_text(mouse + Vector2(-100, 42), "No shells", 15, Style.BAD, HORIZONTAL_ALIGNMENT_CENTER, 200)
	_hit_mark(mouse)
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
	var o := Vector2(24, size.y - 284)
	draw_rect(Rect2(o, Vector2(376, 260)), PANEL)
	_text(o + Vector2(14, 26), "%s, %s" % [me.spec.name, me.spec.role.to_lower()], 17)
	_text(o + Vector2(262, 26), "%d km/h" % roundi(absf(me.speed()) * 3.6), 17, INK, HORIZONTAL_ALIGNMENT_RIGHT, 100)
	var own: Dictionary = game.client.own
	var carried: PackedStringArray = []
	if own.smoke > 0:
		carried.append("%s  smoke x%d" % [Keys.title("smoke"), own.smoke])
	if own.douse > 0:
		carried.append("%s  extinguisher" % Keys.title("douse"))
	if carried:
		_text(o + Vector2(2, -10), "     ".join(carried), 15)
	picture.follow(me, me.gear() | (Defs.GEAR_SMOKE if own.smoke > 0 else 0))
	var half := 112.0
	var c := o + Vector2(114, 148)
	draw_texture_rect(picture.get_texture(), Rect2(c - Vector2.ONE * half, Vector2.ONE * half * 2.0), false)
	# a glow where something is damaged, at the part's true place in the tank
	var k := half / picture.reach
	var beat := 0.75 + 0.25 * sin(Time.get_ticks_msec() * 0.006)
	for box in Ballistics.outer_boxes(me.spec) + Ballistics.inner_boxes(me.spec):
		if box.part < 0 or me.part(box.part) == Defs.OK:
			continue
		if box.turret:
			draw_set_transform(c + Vector2(0, me.spec.turret_z) * k, -me.turret)
		else:
			draw_set_transform(c)
		var broken := me.part(box.part) == Defs.BROKEN
		var h := (Vector2(box.h.x, box.h.z) * k).max(Vector2(3.5, 3.5))
		var r := Rect2(Vector2(box.c.x, box.c.z) * k - h, h * 2.0)
		for spread: float in [9.0, 4.0]:
			draw_texture_rect(Effects.puff(), r.grow(spread), false, Color(STATE[me.part(box.part)], beat if broken else 0.65))
	draw_set_transform(Vector2.ZERO)
	for i in Defs.PARTS:
		var y := o.y + 64 + i * 21
		draw_circle(Vector2(o.x + 224, y - 5), 3.5, STATE[me.part(i)] if me.part(i) else Color(0.55, 0.55, 0.52))
		var state: String = ["", " damaged", " BROKEN"][me.part(i)]
		_text(Vector2(o.x + 234, y), Defs.PART_NAMES[i] + state, 13, STATE[me.part(i)] if me.part(i) > 0 else Color(INK, 0.75))

func _shells(me: TankSim) -> void:
	var w := 176.0
	var o := Vector2(size.x * 0.5 - w * 1.5 - 8, size.y - 74)
	for i in 3:
		var r := Rect2(o + Vector2(i * (w + 8), 0), Vector2(w, 46))
		var on := me.shell_type == i
		draw_rect(r, Color(0.32, 0.33, 0.2, 0.85) if on else PANEL)
		var col := INK if me.shells[i] > 0 else Color(INK, 0.35)
		_text(r.position + Vector2(10, 29), "%s  %s" % [Keys.title("shell%d" % (i + 1)), Defs.SHELL_NAMES[i]], 14, col)
		_text(r.position + Vector2(0, 31), str(me.shells[i]), 21, col, HORIZONTAL_ALIGNMENT_RIGHT, w - 10)
		if on and me.reload > 0:
			draw_rect(Rect2(r.position + Vector2(0, 42), Vector2(w * (1.0 - me.reload / me.reload_time()), 4)), Color(0.95, 0.6, 0.3))

func _score(c: GameClient) -> void:
	var alive := [0, 0]
	for r: Dictionary in c.roster.values():
		if r.team < 2 and r.living:
			alive[r.team] += 1
	var info := c.round_info
	var x := size.x * 0.5
	draw_rect(Rect2(x - 210, 10, 420, 62), PANEL)
	for t in 2:
		var s := -1.0 if t == 0 else 1.0
		var left := x - 200 if t == 0 else x + 60
		var al := HORIZONTAL_ALIGNMENT_LEFT if t == 0 else HORIZONTAL_ALIGNMENT_RIGHT
		_text(Vector2(left, 34), Defs.TEAMS[t], 16, Style.team(t), al, 140)
		_text(Vector2(left, 60), "%d alive" % alive[t], 14, Color(INK, 0.85), al, 140)
		_text(Vector2(x + s * 88 - 30, 46), str(info.wins[t]), 28, Style.team(t), HORIZONTAL_ALIGNMENT_CENTER, 60)
	var t := ceili(info.left)
	_text(Vector2(x - 60, 38), "%d:%02d" % [t / 60, t % 60] if info.phase != Defs.WARMUP else "--:--", 24, Style.BAD if info.phase == Defs.ROUND and t <= 30 else INK, HORIZONTAL_ALIGNMENT_CENTER, 120)
	_text(Vector2(x - 60, 61), ["Warm-up", "Buy", "Round %d" % info.number, "Round over", "Match over"][info.phase], 14, Color(INK, 0.75), HORIZONTAL_ALIGNMENT_CENTER, 120)

func _money(c: GameClient) -> void:
	if c.active:
		_text(Vector2(size.x - 262, size.y - 278), Style.money(c.own.money), 24, Style.GOLD)

func _scoreboard(c: GameClient) -> void:
	var w := 1240.0
	var o := Vector2(size.x * 0.5 - w * 0.5, 84)
	var info := c.round_info
	var rows := [0, 0, 0]
	for r: Dictionary in c.roster.values():
		rows[r.team if r.active else 2] += 1
	var tall := 104.0 + clampi(maxi(rows[0], rows[1]), 4, 20) * 24 + (32 if rows[2] else 0)
	draw_rect(Rect2(o, Vector2(w, tall)), Color(0.05, 0.06, 0.045, 0.93))
	var title := "%s   %s" % [c.server_name, c.terrain.info.name]
	if info.phase == Defs.MATCH_END:
		title = "Draw" if info.wins[0] == info.wins[1] else "%s wins the match" % Defs.TEAMS[0 if info.wins[0] > info.wins[1] else 1]
	_text(o + Vector2(20, 36), title, 24)
	_text(o + Vector2(0, 36), "First to %d, at most %d rounds" % [info.need, info.max], 15, Color(INK, 0.7), HORIZONTAL_ALIGNMENT_RIGHT, w - 20)
	var heads := [["Tanks", 262], ["Drivers", 312], ["Parts", 366], ["Repairs", 410], ["Out", 464], ["Money", 500], ["Ping", 560]]
	for team in 2:
		var x := o.x + 20 + team * (w * 0.5)
		_text(Vector2(x, o.y + 74), "%s  %d" % [Defs.TEAMS[team], info.wins[team]], 19, Style.team(team))
		for h: Array in heads:
			_text(Vector2(x + h[1] - 10, o.y + 74), h[0], 12, Color(INK, 0.6))
		var list := c.roster.values().filter(func(r: Dictionary) -> bool: return r.team == team and r.active)
		list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.kills * 2 + a.drivers > b.kills * 2 + b.drivers)
		for i in mini(list.size(), 20):
			var y := o.y + 100 + i * 24
			var r: Dictionary = list[i]
			var col := Color.WHITE if r.id == c.my_id else INK
			if not r.living:
				col = Color(col, 0.45)
			_text(Vector2(x, y), r.name, 15, col, HORIZONTAL_ALIGNMENT_LEFT, 150)
			_text(Vector2(x + 156, y), Defs.tank(r.kind).name, 14, Color(col, col.a * 0.75))
			var cells := [r.kills, r.drivers, r.parts, r.repairs, r.losses, Style.money(r.money) if r.money >= 0 else "", r.ping]
			for k in cells.size():
				_text(Vector2(x + heads[k][1], y), str(cells[k]), 14, col)
	var rest := c.roster.values().filter(func(r: Dictionary) -> bool: return not r.active).map(func(r: Dictionary) -> String: return "%s (%s)" % [r.name, "watching" if r.team == 2 else "queue %d" % r.line])
	if rest:
		_text(o + Vector2(20, tall - 14), ", ".join(rest).left(170), 14, Color(INK, 0.7))

## The keys that matter now: for the tank while inside, for the crewman on foot.
func _controls(c: GameClient) -> void:
	if modal() or not (c.living and keys_shown()) or (Keys.down("scores") and not typing()):
		return
	var t := func(a: String) -> String: return Keys.title(a)
	var walk: Array = ["forward", "left", "back", "right"].map(func(a: String) -> String: return Keys.title(a))
	var rows := []
	if c.rig.inside:
		rows = [[" ".join(walk), "Drive and turn"], ["Mouse", "Aim"], [t.call("fire"), "Main gun"], [t.call("mg"), "Machine gun"], [t.call("sight"), "Turret view"],
			["%s %s %s" % [t.call("shell1"), t.call("shell2"), t.call("shell3")], "Shell type"], [t.call("smoke"), "Smoke"], [t.call("douse"), "Extinguisher"],
			["Wheel", "Zoom"], [t.call("shop"), "Shop"], ["Hold " + t.call("use"), "Climb out"]]
	else:
		rows = [[" ".join(walk), "Run"], ["Mouse", "Look around"], [t.call("shoot"), "Shoot or throw"], ["%s %s, wheel" % [t.call("weapon1"), t.call("weapon2")], "Pistol, grenade"],
			[t.call("throw"), "Throw at once"], [t.call("jump"), "Jump"], ["Hold " + t.call("crouch"), "Crouch"], [t.call("prone"), "Lie down"], ["Hold " + t.call("walk"), "Walk quietly"],
			["Hold " + t.call("repair"), "Repair"], ["Hold " + t.call("use"), "Climb in"]]
	rows.append([t.call("scores"), "Scoreboard"])
	rows.append([t.call("tips"), "One-shell kills"])
	rows.append(["Esc", "Menu, settings"])
	var step := 20.0
	var o := Vector2(size.x - 264, 84)
	if o.y + rows.size() * step + 56 > size.y - 304:       # a low window: keep clear of the money and the map
		step = maxf(15.0, (size.y - 304 - 56 - o.y) / rows.size())
	var px := 14 if step > 17.0 else 12
	draw_rect(Rect2(o, Vector2(240, rows.size() * step + 52)), Color(PANEL, PANEL.a * 0.8))
	_text(o + Vector2(12, 23), "Tank keys" if c.rig.inside else "Crew keys", 16, Style.GOLD)
	for i in rows.size():
		var y := o.y + 44 + i * step
		_text(Vector2(o.x + 12, y), rows[i][0], px, Color.WHITE)
		_text(Vector2(o.x + 118, y), rows[i][1], px, Color(INK, 0.85))
	_text(o + Vector2(12, 46 + rows.size() * step), "%s: hide this" % t.call("help"), 12, Color(INK, 0.6))
