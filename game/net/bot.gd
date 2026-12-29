class_name Bot
extends Node
## A computer player. It knows only what a person in its place would see or hear.
## In the tank: finds a way, turns its front to the enemy, moves between shots, goes around armor it cannot pierce,
## and climbs out to repair. Without shells or without a tank it fights on foot with pistol and grenades.

const SIGHT_S := 0.4               # how often it looks around
const FORGET_S := 45.0

var client: GameClient
var rng := RandomNumberGenerator.new()
var turn_of := randi() % 2
var shopped := -1
var shots := 0
var results := {}
var seen := {}                    # event name -> count, for the network test

var round_no := -1
var clock := 0.0
var known := {}                   # enemy id -> [place, when, in a tank]
var heard: Array = []             # [rough place, when] of engines and guns
var sweep: Array = []             # places to search when nothing is known
var look := 0.0
var target := 0                   # the enemy tank this player can see
var prey := 0                     # the enemy on foot this player can see
var open_shot := false            # nothing between the gun and the target
var calm := 0.0
var miss := Vector3.ZERO          # nobody aims perfectly
var last_reload := 0.0
var sway := 1.0                   # which way to move or step aside next

var way := PackedVector3Array()
var way_to := Vector3.INF
var way_at := 0
var way_old := 0.0                # when to look for a new way
var stuck := 0.0
var back := 0.0
var back_steer := 0.0
var back_way := -1.0
var traps: Array = []             # where it got stuck lately
var last_yaw := 0.0
var trying := 0.0                 # seconds without getting anywhere
var tried_from := Vector3.INF
var gave_up := false              # the tank cannot get out of here
var dry_for := 0.0                # seconds without a shell
var patience := 25.0
var helpless := 0.0               # seconds with an enemy in sight and nothing to do about it

func _ready() -> void:
	rng.randomize()
	client.happened.connect(_hear)

func _hear(kind: String, d: Dictionary) -> void:
	seen[kind] = seen.get(kind, 0) + 1
	if kind == "my_shot":
		shots += 1
	elif kind == "impact" and d.get("mine", false):
		results[d.result] = results.get(d.result, 0) + 1
	elif kind == "boom" and d.has("pos"):
		_noise(d.pos)
	elif kind == "intel":
		for n: Vector2 in d.noises:
			_noise(Vector3(n.x, 0, n.y))

func _noise(at: Vector3) -> void:
	heard.append([at, clock])
	if heard.size() > 6:
		heard.pop_front()

## Shells first: a tank without them is only a big target.
func _shop() -> void:
	shopped = client.round_info.number
	var wish := ["tungsten5", "toolkit", "smoke", "extinguisher", "front_plates", "side_skirts", "strong_tracks", "long_gun", "loader", "tuning", "optics", "periscope", "camo", "track_links", "sandbags", "power_traverse", "wide_tracks", "ready_rack", "wet_stowage", "flash_hider", "binoculars", "fuel_seal", "first_aid"]
	wish.shuffle()
	for w: String in ["ap5", "ap5", "he5"] + wish.slice(0, 6):
		client.ask("buy", {"item": w})

func _new_round() -> void:
	round_no = client.round_info.number
	known.clear()
	heard.clear()
	sweep.clear()
	traps.clear()
	way = PackedVector3Array()
	way_to = Vector3.INF
	stuck = 0.0
	back = 0.0
	trying = 0.0
	gave_up = false
	helpless = 0.0
	dry_for = 0.0
	patience = rng.randf_range(15, 35)
	calm = 0.0
	target = 0
	prey = 0

func _physics_process(dt: float) -> void:
	if client.practice:                  # one decision for every new picture of the battle is enough
		turn_of += 1
		if turn_of % 2 == 0:
			return
		dt *= 2.0
	clock += dt
	var c := client.command
	for k: String in ["fire", "mg", "use", "repair", "douse", "smoke", "walk", "jump"]:
		c[k] = false
	c.throttle = 0.0
	c.steer = 0.0
	if client.terrain == null:
		return
	if not client.living:
		round_no = -1
		return
	if client.round_info.phase == Defs.BUY and shopped != client.round_info.number:
		_shop()
	if round_no != client.round_info.number:
		_new_round()
	var here := client.rig.at()
	look -= dt
	if look <= 0.0:
		look = SIGHT_S * rng.randf_range(0.8, 1.2)
		_look_around(here)
	var foe: TankSim = client.remotes[target].sim if client.remotes.has(target) and client.remotes[target].sim.alive else null
	var man: DriverSim = client.walkers[prey].man if client.walkers.has(prey) else null
	calm = 0.0 if foe or man else calm + dt
	if client.round_info.phase == Defs.BUY:
		return
	if client.rig.inside:
		_tank(c, foe, man, dt)
	else:
		_crew(c, foe, man, dt)

func _dry() -> bool:
	return client.me.shells[0] + client.me.shells[1] + client.me.shells[2] == 0

func _enemy(id: int) -> bool:
	var info: Dictionary = client.roster.get(id, {})
	return not info.is_empty() and info.team != client.me.team and info.living

# --- what it sees and remembers -----------------------------------------------------

func _look_around(here: Vector3) -> void:
	var eye := client.rig.eye()
	var tanks: Array = []
	var people: Array = []
	for r: GameClient.Remote in client.remotes.values():
		if not r.sim.alive or not _enemy(r.id):
			continue
		if r.state.get("manned", true):
			known[r.id] = [r.sim.pos, clock, true]
			tanks.append([r.sim.pos.distance_squared_to(here), r.id])
	for w: GameClient.Walker in client.walkers.values():
		if _enemy(w.id):
			known[w.id] = [w.man.pos, clock, false]
			people.append([w.man.pos.distance_squared_to(here), w.id])
	tanks.sort()
	people.sort()
	var old := target
	target = 0
	prey = 0
	for f: Array in tanks.slice(0, 4):
		var sim: TankSim = client.remotes[f[1]].sim
		if f[0] < pow(client.rig.sight() * 1.5, 2) and client.terrain.line_of_sight(eye, sim.eye()):
			target = f[1]
			break
	for f: Array in people.slice(0, 3):
		if f[0] < 62500.0 and client.terrain.line_of_sight(eye, client.walkers[f[1]].man.eye()):
			prey = f[1]
			break
	if target and target != old:
		_new_miss()
	open_shot = false
	if target and client.rig.inside:
		var from := client.me.muzzle()
		var to: Vector3 = client.remotes[target].sim.pos + Vector3.UP * 1.2
		open_shot = client.terrain.raycast(from, to) == Vector3.INF
		for r: GameClient.Remote in client.remotes.values():       # not through a teammate
			if r.id != target and r.sim.alive and r.sim.team == client.me.team:
				var line := to - from
				var along := clampf((r.sim.pos - from).dot(line) / line.length_squared(), 0.0, 1.0)
				if along > 0.0 and along < 1.0 and Vector2(r.sim.pos.x - from.x - line.x * along, r.sim.pos.z - from.z - line.z * along).length() < 2.5:
					open_shot = false
	for id: int in known.keys():
		var k: Array = known[id]
		var gone: bool = clock - k[1] > 1.0 and Vector2(k[0].x - here.x, k[0].z - here.z).length() < 35.0
		if gone or not _enemy(id) or clock - k[1] > FORGET_S:
			known.erase(id)
	heard = heard.filter(func(h: Array) -> bool: return clock - h[1] < 25.0 and Vector2(h[0].x - here.x, h[0].z - here.z).length() > 60.0)

func _new_miss() -> void:
	miss = Vector3(rng.randfn(0, 0.6), rng.randfn(0, 0.35), rng.randfn(0, 0.6))

## Where to go: the nearest known enemy, then a noise, then places not yet searched.
func _where(here: Vector3) -> Vector3:
	var best := Vector3.INF
	var far := INF
	for k: Array in known.values():
		var d: float = k[0].distance_to(here) + (clock - k[1]) * 8.0
		if d < far:
			far = d
			best = k[0]
	if best != Vector3.INF:
		return best
	if not heard.is_empty():
		return heard.back()[0]
	if sweep.is_empty():
		_plan_sweep(here)
	if Vector2(sweep[0].x - here.x, sweep[0].z - here.z).length() < 30.0:
		sweep.pop_front()
		if sweep.is_empty():
			_plan_sweep(here)
	return sweep[0]

func _plan_sweep(here: Vector3) -> void:
	var size := client.terrain.size
	var paths := Paths.of(client.terrain)
	if way_to == Vector3.INF:            # the start: one of several lanes, then the enemy's side
		var s: Dictionary = client.terrain.info.spawns
		var red := Vector3(s.red[0], 0, s.red[1])
		var blue := Vector3(s.blue[0], 0, s.blue[1])
		var theirs := blue if here.distance_to(red) < here.distance_to(blue) else red
		var middle := (red + blue) * 0.5
		var across := (blue - red).normalized().cross(Vector3.UP)
		sweep.append(middle + across * size * rng.randf_range(-0.28, 0.28))
		sweep.append(theirs + across * size * rng.randf_range(-0.12, 0.12))
	else:
		for _k in 3:
			sweep.append(Vector3(rng.randf_range(0.12, 0.88) * size, 0, rng.randf_range(0.12, 0.88) * size))
	for i in sweep.size():
		sweep[i] = paths.place(paths.near(paths.cell(sweep[i])))

## The next point to head for on the way to a place.
func _next(here: Vector3, to: Vector3) -> Vector3:
	var paths := Paths.of(client.terrain)
	if way.is_empty() or clock > way_old or Vector2(to.x - way_to.x, to.z - way_to.z).length() > maxf(15.0, here.distance_to(to) * 0.2):
		way = paths.find(here, to, traps)
		way_to = to
		way_at = 0
		way_old = clock + rng.randf_range(8, 14)
	if way.is_empty():
		return to
	while way_at < way.size() - 1 and Vector2(way[way_at].x - here.x, way[way_at].z - here.z).length() < (3.5 if paths.narrow(way[way_at]) else 6.0):
		way_at += 1
	for i in range(mini(way_at + 5, way.size() - 1), way_at, -1):      # cut corners where the ground is free
		if paths.straight(here, way[i]):
			way_at = i
			break
	return way[way_at]

# --- in the tank ----------------------------------------------------------------------

func _tank(c: Dictionary, foe: TankSim, man: DriverSim, dt: float) -> void:
	var me := client.me
	var dry := _dry()
	c.aim = me.pos - me.basis.z * 200.0
	if me.fire_time >= 0.0:
		c.douse = true
		c.use = client.own.douse == 0
		if c.use:
			return
	var stopped := me.part(Defs.TRACK_L) == Defs.BROKEN or me.part(Defs.TRACK_R) == Defs.BROKEN or me.part(Defs.ENGINE) == Defs.BROKEN
	var no_gun := dry or me.part(Defs.GUN) == Defs.BROKEN
	var mg := man != null and me.part(Defs.MG) != Defs.BROKEN and man.pos.distance_to(me.pos) < 220.0
	helpless = helpless + dt if (foe and ((no_gun and stopped) or (stopped and not _bears(me, foe)))) else 0.0
	if gave_up or helpless > 3.0:
		c.use = true
		return
	dry_for = dry_for + dt if dry else 0.0
	if dry and not mg and _time_to_leave():
		c.use = true                       # no shells left: fight on as a crewman
		return
	if not dry and calm > 3.0 and _damage(me) >= 0:
		c.use = true
		return
	if man and mg and (foe == null or dry or man.pos.distance_to(me.pos) < 40.0):
		_shoot_man(c, me, man, dt)
	elif foe and not dry:
		_duel(c, me, foe, no_gun, dt)
	else:
		_drive(c, _where(me.pos), dt)
		if way.size():
			c.aim = me.pos + (way[mini(way_at + 3, way.size() - 1)] - me.pos).normalized() * 200.0
			c.aim.y = me.pos.y + 1.5
	if me.reload > last_reload + 1.0:
		_new_miss()
		sway = -sway if rng.randf() < 0.7 else sway
	last_reload = me.reload

## An empty tank is still armor on tracks: ride it close to the enemy, then fight on foot. Not for ever, though.
func _time_to_leave() -> bool:
	if dry_for > patience:
		return true
	for k: Array in known.values():
		if k[0].distance_to(client.me.pos) < 40.0:
			return true
	return known.is_empty() and heard.is_empty()

## The worst thing to repair, or -1.
func _damage(t: TankSim) -> int:
	var hurt := -1
	for p in Defs.PARTS:
		if t.part(p) == Defs.BROKEN and p != Defs.AMMO:
			return p
		if p <= Defs.GUN and t.part(p) == Defs.DAMAGED:
			hurt = p
	return hurt

## Can the gun be turned to this tank without turning the hull?
func _bears(me: TankSim, foe: TankSim) -> bool:
	var to := foe.pos - me.pos
	var angle := absf(angle_difference(me.yaw, atan2(-to.x, -to.z)))
	return (me.part(Defs.RING) != Defs.BROKEN and angle <= deg_to_rad(me.spec.traverse_deg)) or absf(angle_difference(me.yaw + me.turret, atan2(-to.x, -to.z))) < 0.02

func _duel(c: Dictionary, me: TankSim, foe: TankSim, no_gun: bool, dt: float) -> void:
	var to := foe.pos - me.pos
	var far := to.length()
	var fly: float = far / me.spec.muzzle_ms
	var pen: float = lerpf(me.spec.pen[0], me.spec.pen[1], clampf(far / 500.0, 0.0, 1.0))
	c.shell = Defs.TUNGSTEN if me.shells[Defs.TUNGSTEN] > 0 else (Defs.AP if me.shells[Defs.AP] > 0 else Defs.HE)
	if c.shell == Defs.TUNGSTEN:
		pen *= 1.25
	var facing := absf(angle_difference(foe.yaw, atan2(to.x, to.z)))      # 0: its front points at us
	var too_hard: bool = facing < 0.9 and pen < foe.spec.armor.front
	c.aim = foe.pos - foe.basis.z * foe.speed() * fly + miss + Vector3.UP * (0.6 if too_hard else 1.2)      # low: the tracks
	c.fire = not no_gun and open_shot and me.gun_dir().dot((c.aim - me.muzzle()).normalized()) > 1.0 - 0.0005 * clampf(100.0 / far, 0.2, 3.0) - 0.0004
	c.smoke = client.own.smoke > 0 and (no_gun or me.part(Defs.TRACK_L) == Defs.BROKEN or me.part(Defs.TRACK_R) == Defs.BROKEN) and rng.randf() < dt
	if no_gun:                             # back away, front to the enemy, and repair out of its sight
		_face(c, me, to, -1.0)
		return
	var round_side := signf(foe.basis.x.dot(-to))
	if not open_shot or far > client.rig.sight() * 0.85:
		_drive(c, foe.pos, dt)
	elif too_hard and far > 40.0:
		_drive(c, foe.pos + foe.basis.x * (round_side if round_side != 0.0 else 1.0) * 70.0 + foe.basis.z * 40.0, dt)
	else:
		var move := 0.0
		if me.reload > 1.2:                # a moving tank is harder to hit; stand still for the next shot
			move = sway * 0.8 if far > 60.0 else -0.8
		_face(c, me, to, move)

## Turn the front to something, and roll forward or back meanwhile.
func _face(c: Dictionary, me: TankSim, to: Vector3, move: float) -> void:
	var angled: float = 0.0 if me.spec.traverse_deg < 90 else 0.35 * (1.0 if me.id % 2 else -1.0)
	var turn := angle_difference(me.yaw, atan2(-to.x, -to.z) + angled)
	c.throttle = move if absf(turn) < 0.8 else 0.0
	c.steer = clampf(-turn * 2.0, -1, 1) * (-1.0 if c.throttle < 0.0 else 1.0) if absf(turn) > 0.05 else 0.0

func _shoot_man(c: Dictionary, me: TankSim, man: DriverSim, dt: float) -> void:
	var to := man.pos - me.pos
	c.aim = man.middle()
	c.shell = Defs.HE if me.shells[Defs.HE] > 0 else Defs.AP
	var on := me.gun_dir().dot((c.aim - me.muzzle()).normalized())
	c.mg = on > 0.999
	c.fire = on > 0.9995 and me.shells[Defs.HE] > 0 and to.length() > 15.0
	if me.spec.traverse_deg < 90 and absf(angle_difference(me.yaw, atan2(-to.x, -to.z))) > 0.15:
		_face(c, me, to, 0.0)
	elif to.length() < 35.0:                   # out of reach of grenades
		_face(c, me, to, -1.0)
	elif to.length() > 120.0:
		_drive(c, man.pos, dt)
		c.throttle *= 0.6
		c.aim = man.middle()

func _drive(c: Dictionary, goal: Vector3, dt: float) -> void:
	var me := client.me
	if tried_from == Vector3.INF or tried_from.distance_to(me.pos) > 8.0:
		tried_from = me.pos
		trying = 0.0
	trying += dt
	if trying > 45.0:
		gave_up = true
	if back > 0.0:
		back -= dt
		c.throttle = back_way
		c.steer = back_steer
		return
	var to := _next(me.pos, goal) - me.pos
	to.y = 0.0
	if to.length() < 5.0 and way_at >= way.size() - 1:
		sweep = sweep.slice(1) if known.is_empty() and heard.is_empty() else sweep
		known.clear()
		heard.clear()
		return
	var turn := angle_difference(me.yaw, atan2(-to.x, -to.z))
	var slow := 1.0
	var fwd := Vector3(-sin(me.yaw), 0, -cos(me.yaw))
	var right := Vector3(cos(me.yaw), 0, -sin(me.yaw))
	for r: GameClient.Remote in client.remotes.values():      # around tanks and wrecks
		var d := r.sim.pos - me.pos
		var along := d.dot(fwd)
		var over := d.dot(right)
		if along > 0.0 and along < 18.0 and absf(over) < 5.0 and absf(turn) < 1.2:
			turn += 0.75 if over > 0.0 else -0.75        # to the left of what is on the right
			slow = 0.6
			break
	c.steer = clampf(-turn * 2.0, -1, 1)
	c.throttle = clampf(1.25 - absf(turn) * 1.1, 0, 1) * slow
	var paths := Paths.of(client.terrain)
	if me.speed() > 5.0 and (paths.narrow(me.pos) or paths.narrow(way[way_at])):      # carefully between trees
		c.throttle = 0.0 if me.speed() > 7.0 else minf(c.throttle, 0.35)
	stuck = stuck + dt if absf(me.speed()) < 0.4 and absf(angle_difference(last_yaw, me.yaw)) < 0.1 * dt else 0.0
	last_yaw = me.yaw
	if stuck > 1.0:                        # against a tree or a wall: roll out of it, mostly straight back
		stuck = 0.0
		_way_out(me)
		traps.append(me.pos + fwd * me.half().y * (1.0 if back_way <= 0.0 else -1.0))
		if traps.size() > 5:
			traps.pop_front()
		way = PackedVector3Array()

## Which way is out? Drive a copy of the tank with every pair of pedals, and take what gets farthest.
func _way_out(me: TankSim) -> void:
	var others: Array = client.remotes.values().map(func(r: GameClient.Remote) -> TankSim: return r.sim)
	var trial := TankSim.new()
	trial.id = me.id
	trial.spec = me.spec
	trial.items = me.items
	trial.kind = me.kind
	var start := me.save()
	var arc := clampf(deg_to_rad(me.spec.pivot_dps) * me.spec.hull[0] * 0.43 / (me.spec.speed_kmh[0] / 3.6), 0.05, 0.4)      # swings around one track
	var best := -1.0
	for pedals: Vector2 in [Vector2(-1, 0), Vector2(1, 0), Vector2(-1, 1), Vector2(-1, -1), Vector2(1, 1), Vector2(1, -1), Vector2(-arc * 3.0, 1), Vector2(-arc * 3.0, -1), Vector2(arc, 1), Vector2(arc, -1), Vector2(0, 1), Vector2(0, -1)]:
		trial.restore(start, client.terrain)
		var moves := 0
		for k in 45:
			var was := trial.pos
			var yaw_was := trial.yaw
			trial._drive(pedals.x, pedals.y, Defs.TICK, client.terrain, others)
			if trial.pos != was or trial.yaw != yaw_was:
				moves = k
			elif k > 8:
				break
		var gain := trial.pos.distance_to(me.pos) + absf(angle_difference(trial.yaw, me.yaw)) * 0.4 + rng.randf() * 0.8
		if moves > 3 and gain > best:
			best = gain
			back_way = pedals.x
			back_steer = pedals.y
			back = 0.4 + moves * Defs.TICK

# --- on foot --------------------------------------------------------------------------

func _crew(c: Dictionary, foe: TankSim, man: DriverSim, dt: float) -> void:
	var me := client.me
	var here := client.rig.driver.pos
	c.stance = DriverSim.STAND
	var mine := me.alive and not _dry() and not gave_up and me.fire_time < 0.0       # the tank is worth going back to
	var hurt := _damage(me) if mine else -1
	if man and man.pos.distance_to(here) < 75.0:
		_shoot_it_out(c, man, dt)
		return
	if mine and hurt < 0:
		c.use = client.rig.can_enter()
		if not c.use:
			_walk(c, me.pos, dt)
		return
	if foe and foe.pos.distance_to(here) < 32.0:
		_bomb(c, foe, dt)
		return
	if mine and here.distance_to(me.pos) < 60.0:
		_mend(c, me, hurt, dt)
		return
	if calm > 2.0:
		for r: GameClient.Remote in client.remotes.values():       # a teammate's tank needs hands
			if r.sim.team == me.team and r.sim.alive and r.id != me.id and absf(r.sim.speed()) < 0.3 and r.sim.pos.distance_to(here) < 90.0:
				var bad: Array = [r.state.get("track_l", 0), r.state.get("track_r", 0), r.state.get("engine", 0), r.state.get("gun_state", 0)]
				if bad.has(Defs.BROKEN):
					r.sim.settle(client.terrain)
					_mend(c, r.sim, bad.find(Defs.BROKEN), dt)
					return
	var goal := _where(here)
	_walk(c, goal, dt)
	if foe and foe.pos.distance_to(here) < 160.0:              # not in a straight line toward a gun
		if rng.randf() < dt * 0.8:
			sway = -sway
		var aside := Vector2(c.steer, c.throttle).orthogonal() * sway * 0.6
		c.steer += aside.x
		c.throttle += aside.y

func _shoot_it_out(c: Dictionary, man: DriverSim, dt: float) -> void:
	var here := client.rig.driver.pos
	var far := man.pos.distance_to(here)
	if far > 40.0:
		_walk(c, man.pos, dt)
	elif rng.randf() < dt * 1.2:
		sway = [-1.0, 0.0, 1.0][rng.randi() % 3]
	if far <= 40.0:
		var to := (man.pos - here).normalized()
		c.steer = -to.z * sway                                  # step aside now and then
		c.throttle = -to.x * sway
		c.stance = DriverSim.CROUCH if sway == 0.0 else DriverSim.STAND
	c.aim = man.middle() + Vector3(rng.randfn(0, 0.3), rng.randfn(0, 0.2), rng.randfn(0, 0.3))
	c.fire = rng.randf() < dt * 2.0 and not _friend_before(man.middle())
	c.smoke = not c.fire and far > 12.0 and far < 38.0 and rng.randf() < dt * 0.25
	if c.smoke:
		c.aim = Grenade.aim_for(client.rig.eye(), man.pos, c.stance)

## Would a pistol shot at this place meet a teammate?
func _friend_before(to: Vector3) -> bool:
	var from := client.rig.eye()
	for w: GameClient.Walker in client.walkers.values():
		if w.id != client.my_id and client.roster.get(w.id, {}).get("team", -1) == client.me.team:
			var spot := Geometry3D.get_closest_point_to_segment(w.man.middle(), from, to)
			if spot.distance_to(w.man.middle()) < 1.0:
				return true
	return false

## Grenades break tracks, guns and optics. Then the crew has to come out.
func _bomb(c: Dictionary, foe: TankSim, dt: float) -> void:
	var here := client.rig.driver.pos
	var to := foe.pos - here
	if to.length() < 12.0:
		_walk(c, here - to.normalized() * 10.0, dt)
	elif rng.randf() < dt:
		sway = -sway
	if to.length() >= 12.0:
		var aside := to.normalized().cross(Vector3.UP) * sway
		c.steer = aside.x
		c.throttle = -aside.z
	c.smoke = rng.randf() < dt * 1.5
	if c.smoke:
		c.aim = Grenade.aim_for(client.rig.eye(), foe.pos, 0)

func _mend(c: Dictionary, t: TankSim, part: int, dt: float) -> void:
	var here := client.rig.driver.pos
	if here.distance_to(t.pos) > 14.0:
		_walk(c, t.pos, dt)
		return
	var spot := t.part_place(part)
	var out := spot - t.pos
	var side := t.basis.x * (signf(t.basis.x.dot(here - t.pos)) if absf(t.basis.x.dot(out)) < 0.8 else signf(t.basis.x.dot(out)))
	spot += side * (t.half().x + 0.7 - absf(t.basis.x.dot(out)))
	if Vector2(spot.x - here.x, spot.z - here.z).length() > 0.7:
		if signf(t.basis.x.dot(here - t.pos)) != signf(t.basis.x.dot(side)) and t.covers(here, 1.0):
			spot = t.pos + t.basis.z * (t.half().y + 2.0) + side * 0.5     # walk around the back
			if absf(t.basis.z.dot(here - t.pos)) < t.half().y + 0.8:
				spot = here + t.basis.z * 3.0
		_step_to(c, spot)
	else:
		c.repair = true

func _walk(c: Dictionary, to: Vector3, dt: float) -> void:
	var here := client.rig.driver.pos
	if back > 0.0:                         # something is in the way: go around it
		back -= dt
		var d := (to - here).normalized().cross(Vector3.UP) * back_steer
		_step_to(c, here + d * 10.0)
		return
	var next := to
	if here.distance_to(to) > 20.0:
		next = _next(here, to)
		if way_at >= way.size() - 1 and Vector2(next.x - here.x, next.z - here.z).length() < 6.0:
			next = to                        # the last bit may lead between trees
	elif Vector2(to.x - here.x, to.z - here.z).length() < 2.0:
		known.clear()
		heard.clear()
	_step_to(c, next)
	stuck = stuck + dt if Vector2(client.rig.driver.vel.x, client.rig.driver.vel.z).length() < 0.6 else 0.0
	if stuck > 0.8:
		stuck = 0.0
		c.jump = true
		back = rng.randf_range(0.8, 2.0)
		back_steer = [-1.0, 1.0][rng.randi() % 2]
		way = PackedVector3Array()

func _step_to(c: Dictionary, to: Vector3) -> void:
	var d := to - client.rig.driver.pos
	var dir := Vector2(d.x, d.z).normalized()
	c.steer = dir.x
	c.throttle = -dir.y
	c.aim = client.rig.eye() + Vector3(dir.x, 0, dir.y) * 50.0
