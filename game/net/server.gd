class_name GameServer
extends Node
## The authority: runs every tank and shell, and tells each player only what they may know.

const RESPAWN_S := 6.0
const VISION_TICKS := 10
const FIRE_REVEAL_S := 3.0

class Player:
	var peer: int
	var link: ENetPacketPeer
	var tank := TankSim.new()
	var active := false
	var kind := 0
	var slot := 0
	var queue: Array = []
	var last_seq := 0
	var acked := 0
	var budget := 0
	var idle := 0
	var respawn_in := 0.0
	var revealed := 0.0
	var sees: Dictionary = {}      # enemy id -> true
	var kills := 0
	var losses := 0
	var last_hit_by := 0
	var messages := 0
	var last := {"throttle": 0.0, "steer": 0.0, "aim": Vector3.ZERO, "fire": false, "shell": 0}

var net: Net
var terrain: Terrain
var players: Dictionary = {}       # peer -> Player
var hosted := false                # started from the game: stop when everyone is gone, even if that game crashed
var empty_for := 0.0
var tanks: Array = []
var by_id: Dictionary = {}
var shells: Array = []
var rng := RandomNumberGenerator.new()
var tick := 0
var next_id := 1
var next_shell := 1
var server_name := "Tank server"
var friendly_fire := false
var peer: ENetMultiplayerPeer
var busy_us := 0
var busy_max := 0
var sent_bytes := 0

func start(n: Net, map_slug: String, port: int) -> Error:
	net = n
	net.host = self
	rng.randomize()
	terrain = Terrain.load_map(map_slug)
	peer = ENetMultiplayerPeer.new()
	var err := peer.create_server(port, 256, 4)
	if err != OK:
		return err
	net.multiplayer.multiplayer_peer = peer
	net.multiplayer.server_relay = false
	net.multiplayer.peer_disconnected.connect(_on_left)
	net.multiplayer.peer_connected.connect(_on_connected)
	print("Server ready: map %s, port %d" % [map_slug, port])
	return OK

func _on_connected(id: int) -> void:
	await get_tree().create_timer(8.0).timeout
	if not players.has(id) and id in net.multiplayer.get_peers():
		peer.disconnect_peer(id)       # connected but never said hello

func _on_left(id: int) -> void:
	if not players.has(id):
		return
	var p: Player = players[id]
	print("%s left" % p.tank.name)
	players.erase(id)
	tanks.erase(p.tank)
	by_id.erase(p.tank.id)
	_fill_places()
	_send_roster()

func on_hello(id: int, protocol: int, player_name: String, team: int, kind: int) -> void:
	if players.has(id):
		return
	if protocol != Defs.PROTOCOL:
		net.refused.rpc_id(id, "Your game version does not match this server. Please update the game.")
		get_tree().create_timer(1.0).timeout.connect(func() -> void:
			if id in net.multiplayer.get_peers():
				peer.disconnect_peer(id))
		return
	var p := Player.new()
	p.peer = id
	p.link = peer.get_peer(id)
	p.tank.id = next_id
	next_id = next_id % 65000 + 1
	var clean := ""
	for c in player_name.left(20):
		if c.unicode_at(0) >= 32 and c != "[" and c != "]":
			clean += c
	p.tank.name = clean.strip_edges() if clean.strip_edges() != "" else "Player %d" % p.tank.id
	p.tank.team = clampi(team, 0, 1)
	p.kind = clampi(kind, 0, Defs.TANK_IDS.size() - 1)
	players[id] = p
	by_id[p.tank.id] = p
	net.welcome.rpc_id(id, p.tank.id, terrain.slug, server_name)
	_fill_places()
	_send_roster()
	print("%s joined %s in a %s" % [p.tank.name, ["Red", "Blue"][p.tank.team], Defs.tank(p.kind).name])

## Everyone who can still be sent something (a player may be halfway through leaving).
func _reachable() -> Array:
	return players.values().filter(func(p: Player) -> bool: return p.link.get_state() == ENetPacketPeer.STATE_CONNECTED)

func _team_size(team: int) -> int:
	return players.values().filter(func(p: Player) -> bool: return p.active and p.tank.team == team).size()

func _fill_places() -> void:
	for p: Player in players.values():
		if p.active:
			continue
		var mine := _team_size(p.tank.team)
		var other := _team_size(1 - p.tank.team)
		if mine + other >= Defs.MAX_ACTIVE:
			return
		if mine >= Defs.MAX_ACTIVE / 2 or mine >= other + 2:
			p.tank.team = 1 - p.tank.team
			net.event.rpc_id(p.peer, "notice", {"text": "That team is full, so you joined %s." % ["Red", "Blue"][p.tank.team]})
		p.active = true
		tanks.append(p.tank)
		_spawn(p)

func _spawn(p: Player) -> void:
	var taken := {}
	for q: Player in players.values():
		if q != p and q.active and q.tank.team == p.tank.team and q.tank.alive:
			for s in 20:
				if q.tank.pos.distance_to(terrain.spawn(p.tank.team, s).origin) < 10.0:
					taken[s] = true
	for s in 20:
		if not taken.has(s):
			p.slot = s
			break
	p.tank.setup(p.kind)
	p.tank.spawn_at(terrain.spawn(p.tank.team, p.slot), terrain)
	p.queue.clear()
	p.respawn_in = 0.0
	p.last_hit_by = 0
	_send_roster.call_deferred()

func on_respawn(id: int, kind: int) -> void:
	var p: Player = players.get(id)
	if p == null or not p.active:
		return
	p.kind = clampi(kind, 0, Defs.TANK_IDS.size() - 1)
	if p.tank.alive:
		_lose(p, "abandoned")

func on_input(id: int, data: PackedByteArray) -> void:
	var p: Player = players.get(id)
	if p == null:
		return
	p.messages += 1
	if p.messages > 90:                 # three times the normal rate
		return
	for i: Dictionary in Wire.unpack_inputs(data):
		if i.seq > p.last_seq and i.seq < p.last_seq + 100000:
			p.last_seq = i.seq
			p.queue.append(i)
	while p.queue.size() > 12:
		p.queue.pop_front()

func _physics_process(_dt: float) -> void:
	if terrain == null or peer == null:
		return
	var t0 := Time.get_ticks_usec()
	tick += 1
	for p: Player in players.values():
		if p.active:
			_step_player(p)
	_step_shells()
	_step_vision()
	if tick % 2 == 0:
		_send_snapshots()
	if tick % 30 == 0:
		for p: Player in players.values():
			p.messages = 0
	if hosted:
		empty_for = 0.0 if players.size() > 0 else empty_for + Defs.TICK
		if empty_for > 20.0:
			print("Nobody is here, stopping.")
			get_tree().quit()
	var took := Time.get_ticks_usec() - t0
	busy_us += took
	busy_max = maxi(busy_max, took)
	if tick % 300 == 0 and players.size() > 0:
		print("load: %d players, %.1f ms average and %.1f ms worst per step (limit 33), %.0f kbit/s per player" % [players.size(), busy_us / 300000.0, busy_max / 1000.0, sent_bytes * 8.0 / 10000.0 / players.size()])
		busy_us = 0
		busy_max = 0
		sent_bytes = 0

func _step_player(p: Player) -> void:
	var s := p.tank
	p.revealed = maxf(0.0, p.revealed - Defs.TICK)
	if not s.alive:
		p.respawn_in -= Defs.TICK
		if not p.queue.is_empty():
			p.acked = p.queue.back().seq
			p.queue.clear()
		if p.respawn_in <= 0.0:
			_spawn(p)
		return
	if s.fire_time >= 0.0:
		s.fire_time -= Defs.TICK
		if s.fire_time < 0.0:
			_lose(p, "burned out")
			return
	# One input is one step of time. The budget stops a client from gaining speed by sending more.
	p.budget = mini(p.budget + 1, 8)
	if p.queue.is_empty():
		p.idle += 1
		if p.idle > 10:
			p.budget = 0
			p.last.throttle = 0.0
			p.last.steer = 0.0
			p.last.fire = false
			s.step(p.last, Defs.TICK, terrain, tanks)
		return
	p.idle = 0
	var steps := 0
	while p.budget > 0 and not p.queue.is_empty() and (steps == 0 or p.queue.size() > 2):
		p.last = p.queue.pop_front()
		p.acked = p.last.seq
		p.budget -= 1
		steps += 1
		if s.step(p.last, Defs.TICK, terrain, tanks):
			_fire(p)

func _fire(p: Player) -> void:
	var s := p.tank
	var sh := Ballistics.Shell.new()
	sh.id = next_shell
	next_shell += 1
	sh.owner = s.id
	sh.type = s.fired_type
	sh.pen = [s.spec.pen[0] * (1.25 if sh.type == Defs.TUNGSTEN else 1.0), s.spec.pen[1] * (1.25 if sh.type == Defs.TUNGSTEN else 1.0)]
	sh.pos = s.muzzle()
	var spread := 0.0012 * (2.0 if s.part(Defs.GUN) == Defs.DAMAGED else 1.0)
	var dir := s.gun_dir()
	dir = (dir + Vector3(rng.randfn(0, spread), rng.randfn(0, spread), rng.randfn(0, spread))).normalized()
	sh.vel = dir * float(s.spec.muzzle_ms)
	shells.append(sh)
	p.revealed = FIRE_REVEAL_S
	for q: Player in _reachable():
		if not q.active:
			continue
		if q.tank.team != s.team:
			_look(q, p)
		if q == p or q.tank.team == s.team or q.sees.has(s.id):
			net.event.rpc_id(q.peer, "shot", {"id": sh.id, "by": s.id, "pos": sh.pos, "vel": sh.vel})
		else:
			var rough := Vector3(snappedf(s.pos.x, 80.0), s.pos.y, snappedf(s.pos.z, 80.0))
			net.event.rpc_id(q.peer, "boom", {"pos": rough})

func _step_shells() -> void:
	for sh: Ballistics.Shell in shells.duplicate():
		sh.life -= Defs.TICK
		if sh.life <= 0.0:
			shells.erase(sh)
			continue
		var step := sh.vel * Defs.TICK + Vector3.DOWN * 0.5 * Defs.GRAVITY * Defs.TICK * Defs.TICK
		var limit := step.length()
		var ground := terrain.raycast(sh.pos, sh.pos + step)
		if ground != Vector3.INF:
			limit = minf(limit, sh.pos.distance_to(ground))
		var best := {}
		var target: TankSim
		var factor := sh.factor
		var kept := factor
		for t: TankSim in tanks:
			if not t.alive or (t.id == sh.owner and sh.bounces == 0):
				continue
			sh.factor = factor
			var r := Ballistics.hit_tank(sh, step, t, rng)
			if not r.is_empty() and r.t <= limit and (best.is_empty() or r.t < best.t):
				best = r
				target = t
				kept = sh.factor
		sh.factor = kept
		if target != null:
			_impact(sh, target, best)
			if best.done:
				shells.erase(sh)
			else:
				sh.bounces += 1
				sh.factor *= 0.5
				sh.vel = best.vel
				sh.pos = best.pos + best.normal * 0.05
		elif ground != Vector3.INF:
			shells.erase(sh)
			if sh.type == Defs.HE:
				for t: TankSim in tanks:
					if t.alive and t.pos.distance_to(ground) < 9.0:
						_hurt(sh, t, Ballistics.blast_world(t, ground, rng))
			_tell_impact(sh, null, {"result": Defs.HIT_GROUND, "pos": ground, "normal": terrain.normal(ground.x, ground.z), "done": true, "parts": {}})
		else:
			sh.travelled += step.length()
			sh.pos += step
			sh.vel += Vector3.DOWN * Defs.GRAVITY * Defs.TICK
			if sh.pos.x < 0 or sh.pos.z < 0 or sh.pos.x > terrain.size or sh.pos.z > terrain.size:
				shells.erase(sh)

func _impact(sh: Ballistics.Shell, t: TankSim, r: Dictionary) -> void:
	_tell_impact(sh, t, r)
	_hurt(sh, t, r.parts)

func _hurt(sh: Ballistics.Shell, t: TankSim, parts: Dictionary) -> void:
	var victim: Player = by_id.get(t.id)
	var shooter: Player = by_id.get(sh.owner)
	if victim == null or parts.is_empty():
		return
	if shooter and shooter.tank.team == t.team and shooter != victim and not friendly_fire:
		return
	victim.last_hit_by = sh.owner
	for part: int in parts:
		var before := t.part(part)
		t.hp[part] = maxf(0.0, t.hp[part] - parts[part])
		if t.part(part) == Defs.BROKEN and before != Defs.BROKEN:
			if part == Defs.FUEL and t.fire_time < 0.0:
				t.fire_time = 15.0
	if t.part(Defs.AMMO) == Defs.BROKEN:
		_lose(victim, "ammunition exploded")

func _tell_impact(sh: Ballistics.Shell, t: TankSim, r: Dictionary) -> void:
	for q: Player in _reachable():
		var mine := q.tank.id == sh.owner
		var me := t != null and q.tank == t
		if not (mine or me or (q.active and q.tank.pos.distance_to(r.pos) < q.tank.sight())):
			continue
		var d := {"id": sh.id, "result": r.result, "pos": r.pos, "normal": r.normal, "done": r.done, "he": sh.type == Defs.HE, "target": t.id if t and (me or mine or q.tank.team == t.team or q.sees.has(t.id)) else 0}
		if not r.done:
			d.vel = r.vel
		if mine or me:
			d.mine = mine
			d.parts = r.parts.keys().filter(func(p: int) -> bool: return me or Defs.OUTSIDE[p])
		net.event.rpc_id(q.peer, "impact", d)

func _lose(p: Player, why: String) -> void:
	p.tank.alive = false
	p.respawn_in = RESPAWN_S
	p.losses += 1
	var by: Player = by_id.get(p.last_hit_by)
	if by and by.tank.team != p.tank.team:
		by.kills += 1
	for q: Player in _reachable():
		var seen := q == p or q.tank.team == p.tank.team or q.sees.has(p.tank.id)
		net.event.rpc_id(q.peer, "lost", {"id": p.tank.id, "by": p.last_hit_by if by else 0, "why": why, "seen": seen})
	_send_roster()

func _look(q: Player, target: Player) -> void:
	var a := q.tank
	var b := target.tank
	var reach := a.sight() * (1.5 if target.revealed > 0.0 else 1.0)
	if a.alive and a.pos.distance_squared_to(b.pos) < reach * reach and terrain.line_of_sight(a.eye(), b.eye()):
		q.sees[b.id] = true
	else:
		q.sees.erase(b.id)

func _step_vision() -> void:
	# every pair is checked three times a second, spread over the steps in between
	var red: Array = []
	var blue: Array = []
	for p: Player in players.values():
		if p.active:
			(red if p.tank.team == 0 else blue).append(p)
	for r: Player in red:
		for b: Player in blue:
			if (r.tank.id + b.tank.id * 7 + tick) % VISION_TICKS != 0:
				continue
			var far := r.tank.pos.distance_to(b.tank.pos)
			var r_reach := r.tank.sight() * (1.5 if b.revealed > 0.0 else 1.0) if r.tank.alive else 0.0
			var b_reach := b.tank.sight() * (1.5 if r.revealed > 0.0 else 1.0) if b.tank.alive else 0.0
			var clear := far < maxf(r_reach, b_reach) and terrain.line_of_sight(r.tank.eye(), b.tank.eye())
			if clear and far < r_reach:
				r.sees[b.tank.id] = true
			else:
				r.sees.erase(b.tank.id)
			if clear and far < b_reach:
				b.sees[r.tank.id] = true
			else:
				b.sees.erase(r.tank.id)

func _send_snapshots() -> void:
	var packed := {}
	for t: TankSim in tanks:
		var one := PackedByteArray()
		Wire.pack_other(one, t, terrain.size)
		packed[t.id] = one
	for p: Player in _reachable():
		var b := PackedByteArray()
		b.resize(9)
		b.encode_u32(0, tick)
		b.encode_u32(4, p.acked)
		b.encode_u8(8, int(p.active))
		if p.active:
			b.append_array(Wire.pack_self(p.tank))
		for t: TankSim in tanks:
			if t != p.tank and (t.team == p.tank.team or p.sees.has(t.id)):
				b.append_array(packed[t.id])
		sent_bytes += b.size() + 40
		net.snapshot.rpc_id(p.peer, b)

func _send_roster() -> void:
	var list := []
	for p: Player in players.values():
		list.append([p.tank.id, p.tank.name, p.tank.team, p.kind if not p.tank.alive else p.tank.kind, p.active, p.kills, p.losses])
	for p: Player in _reachable():
		net.roster.rpc_id(p.peer, list)
