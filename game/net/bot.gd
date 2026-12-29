class_name Bot
extends Node
## A test player: buys, drives at the nearest enemy it sees or the middle of the map, shoots,
## climbs out to repair when no enemy is in sight, and uses its machine gun on drivers.

var client: GameClient
var rng := RandomNumberGenerator.new()
var think := 0.0
var stuck := 0.0
var back := 0.0
var goal := Vector3.ZERO
var turn_of := randi() % 2
var calm := 0.0
var shopped := -1
var shots := 0
var results := {}
var look := 0.0
var side := 0.0
var target := 0                   # the enemy tank this player can shoot at
var seen := {}                    # event name -> count, for the network test

func _ready() -> void:
	rng.randomize()
	client.happened.connect(func(kind: String, d: Dictionary) -> void:
		seen[kind] = seen.get(kind, 0) + 1
		if kind == "my_shot":
			shots += 1
		elif kind == "impact" and d.get("mine", false):
			results[d.result] = results.get(d.result, 0) + 1)

func _shop() -> void:
	shopped = client.round_info.number
	var wish := ["he5", "tungsten5", "toolkit", "smoke", "extinguisher", "front_plates", "side_skirts", "strong_tracks", "long_gun", "loader", "tuning", "optics", "periscope", "camo", "track_links", "sandbags", "power_traverse", "wide_tracks", "ready_rack", "wet_stowage", "flash_hider", "binoculars", "fuel_seal", "first_aid"]
	wish.shuffle()
	for w in wish.slice(0, 7):
		client.ask("buy", {"item": w})

func _physics_process(dt: float) -> void:
	if client.practice:                  # one decision for every new picture of the battle is enough
		turn_of += 1
		if turn_of % 2 == 0:
			return
		dt *= 2.0
	var c := client.command
	for k: String in ["fire", "mg", "use", "repair", "douse", "smoke", "walk", "jump"]:
		c[k] = false
	c.throttle = 0.0
	c.steer = 0.0
	if client.terrain == null or not client.living:
		return
	if client.round_info.phase == Defs.BUY and shopped != client.round_info.number:
		_shop()
	var me := client.me
	var here := client.rig.at()
	var foe: TankSim
	look -= dt
	if look <= 0.0:                      # teammates share what they see: shoot only at what is not behind a hill
		look = 0.4
		_choose_target(me, here)
	if client.remotes.has(target) and client.remotes[target].sim.alive:
		foe = client.remotes[target].sim
	var man: DriverSim
	for w: GameClient.Walker in client.walkers.values():
		if client.roster.get(w.id, {}).get("team", me.team) != me.team and w.man.pos.distance_to(here) < 200.0 and client.terrain.line_of_sight(client.rig.eye(), w.man.eye()):
			man = w.man
	calm = 0.0 if foe or man else calm + dt
	var hurt := -1
	for p in Defs.PARTS:
		if me.alive and me.part(p) == Defs.BROKEN or (p <= Defs.GUN and me.part(p) == Defs.DAMAGED):
			hurt = p
	if not client.rig.inside:
		if (man or foe) and (hurt >= 0 or not me.alive) and _fight(c, foe, man, dt):
			return
		_on_foot(c, me, hurt)
		return
	if me.fire_time >= 0.0:
		c.douse = true
		c.use = client.own.douse == 0
		if c.use:
			return
	if hurt >= 0 and calm > 3.0 and client.round_info.phase == Defs.ROUND:
		c.use = true
		return
	think -= dt
	if think <= 0.0:
		think = rng.randf_range(4, 9)
		var mid := client.terrain.size * 0.5
		goal = Vector3(mid + rng.randf_range(-120, 120), 0, mid + rng.randf_range(-160, 160))
		if rng.randf() < 0.4:              # go where a teammate has seen someone
			for r: GameClient.Remote in client.remotes.values():
				if r.sim.team != me.team and r.sim.alive:
					goal = r.sim.pos
					break
	var to := goal - me.pos
	var turn := angle_difference(me.yaw, atan2(-to.x, -to.z))
	c.steer = clampf(-turn * 2.0, -1, 1)
	c.throttle = clampf(1.2 - absf(turn), 0, 1) if Vector2(to.x, to.z).length() > 25.0 else 0.0
	stuck = stuck + dt if c.throttle > 0.5 and absf(me.speed()) < 0.5 else 0.0
	if stuck > 1.5:
		back = rng.randf_range(1, 2.5)
		stuck = 0.0
	if back > 0.0:
		back -= dt
		c.throttle = -1.0
		c.steer = 0.7
	if man and (foe == null or man.pos.distance_to(here) < foe.pos.distance_to(here)):
		c.aim = man.middle()
		c.throttle *= 0.4
		c.mg = me.gun_dir().dot((c.aim - me.muzzle()).normalized()) > 0.999
		c.shell = Defs.HE if me.shells[Defs.HE] > 0 else Defs.AP
	elif foe:
		c.aim = foe.pos + Vector3.UP * 1.2
		c.shell = Defs.TUNGSTEN if me.shells[Defs.TUNGSTEN] > 0 else Defs.AP
		if me.pos.distance_to(foe.pos) < 250.0:
			c.throttle *= 0.3
		c.fire = me.gun_dir().dot((c.aim - me.muzzle()).normalized()) > 0.9995
		c.smoke = hurt >= 0
	else:
		c.aim = me.pos + to.normalized() * 200.0

func _choose_target(me: TankSim, here: Vector3) -> void:
	target = 0
	var foes: Array = []
	for r: GameClient.Remote in client.remotes.values():
		if r.sim.team != me.team and r.sim.alive and r.sim.pos.distance_to(here) < client.rig.sight() * 1.5:
			foes.append([r.sim.pos.distance_squared_to(here), r.id])
	foes.sort()
	for f: Array in foes.slice(0, 4):
		if client.terrain.line_of_sight(client.rig.eye(), client.remotes[f[1]].sim.eye()):
			target = f[1]
			return

## On foot: the pistol for people, grenades for people and tanks close by.
func _fight(c: Dictionary, foe: TankSim, man: DriverSim, dt: float) -> bool:
	var here := client.rig.driver.pos
	if man and man.pos.distance_to(here) < 70.0:
		c.stance = 1
		c.aim = man.middle() + Vector3(rng.randfn(0, 0.3), rng.randfn(0, 0.2), rng.randfn(0, 0.3))
		c.fire = rng.randf() < dt * 1.5
		c.smoke = not c.fire and rng.randf() < dt * 0.2 and man.pos.distance_to(here) > 12.0
		if c.smoke:
			c.aim = Grenade.aim_for(client.rig.eye(), man.pos, c.stance)
		c.steer = side if man.pos.distance_to(here) < 45.0 else 0.0            # step aside now and then
		if rng.randf() < dt * 1.2:
			side = [-1.0, 0.0, 1.0].pick_random()
		if c.steer != 0.0:
			c.stance = 0
		return true
	if foe and foe.pos.distance_to(here) < 30.0 and foe.pos.distance_to(here) > 10.0:
		c.aim = Grenade.aim_for(client.rig.eye(), foe.pos, 0)
		c.smoke = rng.randf() < dt
		return true
	return false

func _on_foot(c: Dictionary, me: TankSim, hurt: int) -> void:
	c.stance = 0
	if not me.alive:
		var away := (client.rig.driver.pos - me.pos)
		if away.length() < 25.0:
			c.steer = signf(away.x)
			c.throttle = -signf(away.z)
		else:
			c.stance = 2
		return
	if hurt < 0:
		c.use = client.rig.can_enter()
		if not c.use:
			_walk(c, me.pos)
		return
	var spot := me.part_place(hurt)
	var out := (spot - me.pos)
	var side := me.basis.x * (signf(me.basis.x.dot(client.rig.driver.pos - me.pos)) if absf(me.basis.x.dot(out)) < 0.8 else signf(me.basis.x.dot(out)))
	spot += side * (me.half().x + 0.7 - absf(me.basis.x.dot(out)))
	if Vector2(spot.x - client.rig.driver.pos.x, spot.z - client.rig.driver.pos.z).length() > 0.7:
		if signf(me.basis.x.dot(client.rig.driver.pos - me.pos)) != signf(me.basis.x.dot(side)) and me.covers(client.rig.driver.pos, 1.0):
			spot = me.pos + me.basis.z * (me.half().y + 2.0) + side * 0.5     # walk around the back
			if absf(me.basis.z.dot(client.rig.driver.pos - me.pos)) < me.half().y + 0.8:
				spot = client.rig.driver.pos + me.basis.z * 3.0
		_walk(c, spot)
	else:
		c.repair = true

func _walk(c: Dictionary, to: Vector3) -> void:
	var d := to - client.rig.driver.pos
	var way := Vector2(d.x, d.z).normalized()
	c.steer = way.x
	c.throttle = -way.y
	c.aim = client.rig.eye() + Vector3(way.x, 0, way.y) * 50.0
