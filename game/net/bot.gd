class_name Bot
extends Node
## A test player: drives at the nearest enemy it sees, or the middle of the map, and shoots.

var client: GameClient
var rng := RandomNumberGenerator.new()
var think := 0.0
var stuck := 0.0
var back := 0.0
var goal := Vector3.ZERO
var shots := 0
var results := {}

func _ready() -> void:
	rng.randomize()
	client.happened.connect(func(kind: String, d: Dictionary) -> void:
		if kind == "my_shot":
			shots += 1
		elif kind == "impact" and d.get("mine", false):
			results[d.result] = results.get(d.result, 0) + 1)

func _physics_process(dt: float) -> void:
	if client.terrain == null or not client.active or not client.me.alive:
		return
	var me := client.me
	var foe: TankSim
	for r: GameClient.Remote in client.remotes.values():
		if r.sim.team != me.team and r.sim.alive and (foe == null or r.sim.pos.distance_squared_to(me.pos) < foe.pos.distance_squared_to(me.pos)):
			foe = r.sim
	think -= dt
	if think <= 0.0:
		think = rng.randf_range(4, 9)
		var mid := client.terrain.size * 0.5
		goal = Vector3(mid + rng.randf_range(-120, 120), 0, mid + rng.randf_range(-160, 160))
	var to := goal - me.pos
	var turn := angle_difference(me.yaw, atan2(-to.x, -to.z))
	var c := client.command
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
	c.fire = false
	if foe:
		c.aim = foe.pos + Vector3.UP * 1.2
		if me.pos.distance_to(foe.pos) < 250.0:
			c.throttle *= 0.3
		var d: Vector3 = (c.aim - me.muzzle()).normalized()
		c.fire = me.gun_dir().dot(d) > 0.9995
	else:
		c.aim = me.pos + to.normalized() * 200.0
