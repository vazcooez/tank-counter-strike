class_name GameClient
extends Node
## Connects to a server, predicts the player's own tank and smooths everyone else.
## Holds no graphics, so the same code drives bots.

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

var net: Net
var terrain: Terrain
var peer: ENetMultiplayerPeer
var my_id := 0
var server_name := ""
var player_name := "Player"
var want_team := 0
var want_kind := 1
var me := TankSim.new()
var active := false
var remotes: Dictionary = {}
var roster: Dictionary = {}         # id -> {name, team, kind, active, kills, losses}
var seq := 0
var pending: Array = []
var error := Vector3.ZERO           # gap between shown and true position, faded out
var command := {"throttle": 0.0, "steer": 0.0, "aim": Vector3(500, 0, 500), "fire": false, "shell": 0}
var server_tick := 0
var view_tick := 0.0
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
	api.connected_to_server.connect(func() -> void: net.hello.rpc_id(1, Defs.PROTOCOL, player_name, want_team, want_kind))
	api.connection_failed.connect(func() -> void: ended.emit("Could not reach the server."))
	api.server_disconnected.connect(func() -> void: ended.emit("The connection to the server was lost."))
	return OK

func stop() -> void:
	if peer:
		peer.close()

func on_refused(reason: String) -> void:
	ended.emit(reason)

func on_welcome(id: int, map_slug: String, title: String) -> void:
	if not map_slug in Defs.MAPS:
		ended.emit("This server uses a map you do not have.")
		return
	my_id = id
	server_name = title
	if terrain == null:
		terrain = Terrain.load_map(map_slug)
	joined.emit()

func on_roster(list: Array) -> void:
	roster.clear()
	for r: Array in list:
		roster[r[0]] = {"name": r[1], "team": r[2], "kind": r[3], "active": r[4], "kills": r[5], "losses": r[6]}
	var mine: Dictionary = roster.get(my_id, {})
	if not mine.is_empty():
		me.id = my_id
		me.team = mine.team
		me.name = mine.name
		if me.spec.is_empty() or me.kind != mine.kind:
			me.setup(mine.kind)
	roster_changed.emit()

func on_event(kind: String, data: Dictionary) -> void:
	happened.emit(kind, data)

func on_snapshot(b: PackedByteArray) -> void:
	if terrain == null or b.size() < 9 or me.spec.is_empty():
		return
	got_bytes += b.size()
	server_tick = b.decode_u32(0)
	var acked := b.decode_u32(4)
	active = b.decode_u8(8) == 1
	var o := 9
	if active:
		_correct(acked, Wire.unpack_self(b.slice(9, 9 + Wire.SELF_SIZE)))
		o += Wire.SELF_SIZE
	while o + Wire.OTHER_SIZE <= b.size():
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
		r.sim.team = info.team
		r.sim.name = info.name
		if r.sim.spec.is_empty() or r.sim.kind != info.kind:
			r.sim.setup(info.kind)
		if server_tick - r.seen_tick > 15:
			r.frames.clear()
		r.seen_tick = server_tick
		r.frames.append([server_tick, s])
		if r.frames.size() > 12:
			r.frames.pop_front()
	for id: int in remotes.keys():
		if server_tick - remotes[id].seen_tick > 6 or not roster.has(id):
			remotes.erase(id)

func _correct(acked: int, state: Array) -> void:
	var before := me.pos
	var was_alive := me.alive
	while not pending.is_empty() and pending[0].seq <= acked:
		pending.pop_front()
	me.restore(state, terrain)
	var others := _others()
	for i: Dictionary in pending:
		me.step(i, Defs.TICK, terrain, others)
	var gap := before - me.pos
	if not was_alive or gap.length() > 8.0:
		error = Vector3.ZERO
	else:
		error += gap
		corrections = maxf(corrections, gap.length())

func _others() -> Array:
	return remotes.values().map(func(r: Remote) -> TankSim: return r.sim)

func _physics_process(_dt: float) -> void:
	if terrain == null or not active:
		return
	seq += 1
	var i := command.duplicate()
	i.seq = seq
	Wire.quantize(i)
	pending.append(i)
	if pending.size() > 60:
		pending.pop_front()
	if me.alive and me.step(i, Defs.TICK, terrain, _others()):
		happened.emit("my_shot", {})
	net.input.rpc_id(1, Wire.pack_inputs(pending.slice(-3)))
	error *= 0.8

func _process(dt: float) -> void:
	if terrain == null:
		return
	view_tick += dt * 30.0
	var goal := server_tick - DELAY_TICKS
	if absf(view_tick - goal) > 10.0:
		view_tick = goal
	else:
		view_tick = lerpf(view_tick, goal, minf(1.0, dt * 2.0))
	for r: Remote in remotes.values():
		_blend(r)

func _blend(r: Remote) -> void:
	var a: Array = r.frames[0]
	var b: Array = r.frames[-1]
	for f: Array in r.frames:
		if f[0] <= view_tick:
			a = f
		else:
			b = f
			break
	var k := 0.0 if b[0] <= a[0] else clampf((view_tick - a[0]) / float(b[0] - a[0]), 0.0, 1.0)
	var s := r.sim
	s.pos.x = lerpf(a[1].x, b[1].x, k)
	s.pos.z = lerpf(a[1].z, b[1].z, k)
	s.yaw = lerp_angle(a[1].yaw, b[1].yaw, k)
	s.turret = lerp_angle(a[1].turret, b[1].turret, k)
	s.gun = lerpf(a[1].gun, b[1].gun, k)
	s.vl = b[1].speed
	s.vr = b[1].speed
	s.alive = b[1].alive
	r.state = b[1]
	s.settle(terrain)
