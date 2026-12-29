class_name GameClient
extends Node
## Connects to a server, predicts the player's own tank and driver, and smooths everyone else.
## Holds no graphics, so the same code drives test players.

signal joined
signal ended(reason: String)
signal happened(kind: String, data: Dictionary)
signal roster_changed

const DELAY_TICKS := 4.0            # others are shown this far in the past, to smooth lost packets

class Remote:
	var id: int
	var sim := TankSim.new()
	var frames: Array = []          # [tick, state]
	var seen_tick := 0
	var state := {}

class Walker:
	var id: int
	var man := DriverSim.new()
	var frames: Array = []
	var seen_tick := 0
	var working := false

var net: Net
var terrain: Terrain
var peer: ENetMultiplayerPeer
var my_id := 0
var server_name := ""
var allowed: Array = []
var player_name := "Player"
var want_team := 0                  # 2 = watch only
var want_kind := 1
## A computer player that fills a hosted game. Up to 39 share one process, so they take the server's
## word for everything: no prediction and no smoothing, which only a person watching would notice.
var practice := false
var key := ""
var password := ""
var rig := Rig.new()
var me: TankSim = rig.tank
var living := false
var active := false                 # has a fighting place
var ready_to_show := false          # at least one snapshot has arrived
var watch := 0                      # whose eyes a dead player looks through
var work: Array = []                # repair under way: [tank id, part, progress]
var remotes: Dictionary = {}
var walkers: Dictionary = {}
var roster: Dictionary = {}         # id -> {name, team, kind, ...}
var own := {"money": 0, "items": [], "bought": [], "smoke": 0, "douse": 0, "kind": 1, "active": false}
var round_info := {"phase": 0, "left": 0.0, "number": 0, "wins": [0, 0], "results": [], "swapped": false, "max": 13, "need": 7, "why": "", "winner": -1}
var buy_time := 30.0
var seq := 0
var pending: Array = []
var error := Vector3.ZERO           # gap between shown and true position, faded out
var command := Wire.blank_input()
var server_tick := 0
var view_tick := 0.0
var foot_step := Vector3.ZERO       # how far the last step moved the person, to glide between steps
var fire_held := false
var throw_held := false
var pistol_wait := 0
var throw_wait := 0
var heat := 0.0
var corrections := 0.0              # largest recent correction, for the network test
var got_bytes := 0

func start(n: Net, address: String, port: int) -> Error:
	net = n
	net.guest = self
	peer = ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port, 4)
	if err != OK:
		return err
	var api := net.multiplayer
	api.multiplayer_peer = peer
	api.connected_to_server.connect(func() -> void: net.hello.rpc_id(1, Defs.PROTOCOL, {"name": player_name, "team": want_team, "kind": want_kind, "key": key, "password": password, "practice": practice}))
	api.connection_failed.connect(func() -> void: ended.emit("Could not reach the server."))
	api.server_disconnected.connect(func() -> void: ended.emit("The connection to the server was lost."))
	return OK

func stop() -> void:
	if peer:
		peer.close()

func ask(kind: String, data := {}) -> void:
	if peer and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		net.request.rpc_id(1, kind, data)

func on_refused(reason: String) -> void:
	ended.emit(reason)

func on_welcome(info: Dictionary) -> void:
	if not info.map in Defs.MAPS:
		ended.emit("This server uses a map you do not have.")
		return
	my_id = info.id
	me.id = my_id
	server_name = info.server
	allowed = info.tanks
	buy_time = info.buy
	Defs.sight_scale = info.sight
	if terrain == null or terrain.slug != info.map:
		terrain = Terrain.load_map(info.map)
	remotes.clear()
	walkers.clear()
	pending.clear()
	ready_to_show = false
	if me.spec.is_empty():
		me.setup(want_kind)
	joined.emit()

func on_event(kind: String, data: Dictionary) -> void:
	match kind:
		"roster":
			roster.clear()
			for r: Array in data.list:
				roster[r[0]] = {"id": r[0], "name": r[1], "team": r[2], "kind": r[3], "active": r[4], "living": r[5], "kills": r[6], "drivers": r[7], "parts": r[8], "repairs": r[9], "losses": r[10], "ping": r[11], "line": r[12], "money": r[13]}
			var mine: Dictionary = roster.get(my_id, {})
			if not mine.is_empty():
				me.team = mini(mine.team, 1)
				me.name = mine.name
			roster_changed.emit()
		"own":
			own = data
			_refit()
		"round":
			round_info = data
			_zone()
	happened.emit(kind, data)

## Our own tank must have exactly the numbers the server uses, or prediction drifts.
func _refit() -> void:
	me.items.clear()
	for i: String in own.items:
		me.items[i] = true
	me.setup(own.kind if living == false or round_info.phase <= Defs.BUY else me.kind)

func _zone() -> void:
	rig.safe = round_info.phase == Defs.BUY
	if terrain and rig.safe:
		var side: int = 1 - my_team() if round_info.swapped else my_team()
		var c: Array = terrain.info.spawns["red" if side == 0 else "blue"]
		me.hold = Vector3(c[0], c[1], Defs.ZONE_R)
	else:
		me.hold = Vector3.ZERO

func my_team() -> int:
	return mini(roster.get(my_id, {}).get("team", want_team), 1)

func spectator() -> bool:
	return roster.get(my_id, {}).get("team", want_team) == 2

## The team whose view this is; others are enemies.
func view_team() -> int:
	if not living and roster.has(watch):
		return roster[watch].team
	return my_team()

func on_snapshot(b: PackedByteArray) -> void:
	if terrain == null or b.size() < 12:
		return
	got_bytes += b.size()
	server_tick = b.decode_u32(0)
	var acked := b.decode_u32(4)
	active = b.decode_u8(8) & 2 != 0
	watch = b.decode_u16(9)
	var many := b.decode_u8(11)
	var o := 12
	var was := living
	living = b.decode_u8(8) & 1 != 0
	if living:
		if not was:
			pending.clear()
			_refit()
			_zone()
		var got := Wire.unpack_self(b.slice(o, o + Wire.SELF_SIZE))
		work = got[1]
		_correct(acked, got[0], was)
		o += Wire.SELF_SIZE
	else:
		work = []
		rig.driver.alive = false
	ready_to_show = true
	for _k in many:
		if o + Wire.OTHER_SIZE > b.size():
			return
		var s := Wire.unpack_other(b, o, terrain.size)
		o += Wire.OTHER_SIZE
		if not roster.has(s.id):
			continue
		var r: Remote = remotes.get(s.id)
		if r == null:
			r = Remote.new()
			r.id = s.id
			r.sim.id = s.id
			remotes[s.id] = r
		var info: Dictionary = roster[s.id]
		r.sim.team = mini(info.team, 1)
		r.sim.name = info.name
		r.sim.present = true
		if r.sim.spec.is_empty() or r.sim.kind != info.kind:
			r.sim.setup(info.kind)
		_frame(r, s)
	while o + Wire.MAN_SIZE <= b.size():
		var s := Wire.unpack_man(b, o, terrain.size)
		o += Wire.MAN_SIZE
		var w: Walker = walkers.get(s.id)
		if w == null:
			w = Walker.new()
			w.id = s.id
			w.man.alive = true
			walkers[s.id] = w
		_frame(w, s)
	for id: int in remotes.keys():
		if server_tick - remotes[id].seen_tick > 6 or not roster.has(id):
			remotes.erase(id)
	for id: int in walkers.keys():
		if server_tick - walkers[id].seen_tick > 6:
			walkers.erase(id)

func _frame(r: Variant, s: Dictionary) -> void:
	if practice:
		r.seen_tick = server_tick
		var body: Variant = r.man if r is Walker else r.sim
		body.pos = Vector3(s.x, terrain.height(s.x, s.z), s.z)
		if r is Remote:
			r.state = s
			r.sim.alive = s.alive
			r.sim.yaw = s.yaw
			r.sim.vl = s.speed
			r.sim.vr = s.speed
			r.sim.basis = Basis(Vector3.UP, s.yaw)
		else:
			r.man.stance = s.stance
		return
	var jump: bool = not r.frames.is_empty() and Vector2(r.frames[-1][1].x - s.x, r.frames[-1][1].z - s.z).length() > 15.0
	if server_tick - r.seen_tick > 15 or jump:
		r.frames.clear()
	r.seen_tick = server_tick
	r.frames.append([server_tick, s])
	if r.frames.size() > 12:
		r.frames.pop_front()

func _correct(acked: int, state: Array, was: bool) -> void:
	var before := rig.at()
	var before_inside := rig.inside
	if practice:
		rig.restore(state, terrain)
		return
	while not pending.is_empty() and pending[0].seq <= acked:
		pending.pop_front()
	rig.restore(state, terrain)
	var others := _others()
	for i: Dictionary in pending:
		rig.step(i, Defs.TICK, terrain, others)
	var gap := before - rig.at()
	if not was or gap.length() > 8.0 or before_inside != rig.inside:
		error = Vector3.ZERO
	else:
		error += gap
		corrections = maxf(corrections, gap.length())

func _others() -> Array:
	return remotes.values().map(func(r: Remote) -> TankSim: return r.sim) + [me]

func _physics_process(_dt: float) -> void:
	round_info.left = maxf(0.0, round_info.left - Defs.TICK)
	if terrain == null or not living:
		return
	seq += 1
	var i := command.duplicate()
	i.seq = seq
	i.view = server_tick if practice else roundi(view_tick)
	Wire.quantize(i)
	pending.append(i)
	if pending.size() > (3 if practice else 60):
		pending.pop_front()
	if practice:
		if seq % 2 == 0:                    # two steps in one message
			_send_input()
		return
	var from := rig.driver.pos
	var did := rig.step(i, Defs.TICK, terrain, _others())
	foot_step = rig.driver.pos - from
	_weapons(i)
	if did & Rig.FIRED:
		happened.emit("my_shot", {})
	if did & Rig.MG:
		happened.emit("my_mg", {})
	_send_input()
	error *= 0.8

## The server decides what a shot does. This tells our own hands and ears at once.
func _weapons(i: Dictionary) -> void:
	pistol_wait = maxi(0, pistol_wait - 1)
	throw_wait = maxi(0, throw_wait - 1)
	heat = maxf(0.0, heat - Defs.PISTOL_CALM * Defs.TICK)
	if not rig.inside and rig.driver.alive and not rig.safe:
		if i.fire and not fire_held and pistol_wait == 0:
			pistol_wait = GameServer.PISTOL_TICKS
			heat = minf(Defs.PISTOL_WILD, heat + Defs.PISTOL_KICK)
			happened.emit("my_pistol", {})
		if i.smoke and not throw_held and throw_wait == 0:
			throw_wait = GameServer.GRENADE_TICKS
			happened.emit("my_throw", {})
	fire_held = i.fire
	throw_held = i.smoke

func _send_input() -> void:
	if peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		net.input.rpc_id(1, Wire.pack_inputs(pending.slice(-3)))

func _process(dt: float) -> void:
	if terrain == null or practice:
		return
	view_tick += dt * 30.0
	var goal := server_tick - DELAY_TICKS
	if absf(view_tick - goal) > 10.0:
		view_tick = goal
	else:
		view_tick = lerpf(view_tick, goal, minf(1.0, dt * 2.0))
	for r: Remote in remotes.values():
		_blend(r)
	for w: Walker in walkers.values():
		var f := _around(w.frames)
		w.man.pos.x = lerpf(f[0].x, f[1].x, f[2])
		w.man.pos.z = lerpf(f[0].z, f[1].z, f[2])
		w.man.pos.y = terrain.height(w.man.pos.x, w.man.pos.z) + lerpf(f[0].lift, f[1].lift, f[2])
		w.man.pitch = lerpf(f[0].pitch, f[1].pitch, f[2])
		w.man.yaw = lerp_angle(f[0].yaw, f[1].yaw, f[2])
		w.man.stance = f[1].stance
		w.man.moving = f[1].moving
		w.working = f[1].working

## The two states around the shown moment, and how far between them it lies.
func _around(frames: Array) -> Array:
	var a: Array = frames[0]
	var b: Array = frames[-1]
	for f: Array in frames:
		if f[0] <= view_tick:
			a = f
		else:
			b = f
			break
	return [a[1], b[1], 0.0 if b[0] <= a[0] else clampf((view_tick - a[0]) / float(b[0] - a[0]), 0.0, 1.0)]

func _blend(r: Remote) -> void:
	var f := _around(r.frames)
	var s := r.sim
	s.pos.x = lerpf(f[0].x, f[1].x, f[2])
	s.pos.z = lerpf(f[0].z, f[1].z, f[2])
	s.yaw = lerp_angle(f[0].yaw, f[1].yaw, f[2])
	s.turret = lerp_angle(f[0].turret, f[1].turret, f[2])
	s.gun = lerpf(f[0].gun, f[1].gun, f[2])
	s.vl = f[1].speed
	s.vr = f[1].speed
	s.alive = f[1].alive
	r.state = f[1]
	s.settle(terrain)
