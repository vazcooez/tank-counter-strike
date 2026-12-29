class_name Rig
## A player's tank and driver together, and climbing in and out.

const FIRED := 1
const MG := 2

var tank := TankSim.new()
var driver := DriverSim.new()
var inside := true
var use_time := 0.0        # seconds the enter/leave key has been held
var use_lock := false      # the key must be let go before it works again
var safe := false          # no shooting in the buy phase

func start(at: Transform3D, terrain: Terrain) -> void:
	tank.spawn_at(at, terrain)
	driver.health = 100.0
	driver.alive = true
	driver.stance = DriverSim.STAND
	driver.pos = tank.pos
	driver.vel = Vector3.ZERO
	inside = true
	use_time = 0.0
	use_lock = false

func at() -> Vector3:
	return tank.pos if inside else driver.pos

func eye() -> Vector3:
	return tank.eye() if inside else driver.eye()

func sight() -> float:
	return tank.sight() if inside else driver.sight() * (1.6 if tank.items.has("binoculars") else 1.0)

func can_enter() -> bool:
	return not inside and tank.alive and tank.covers(driver.pos, 1.6)

## One step of time. Returns FIRED and MG bits.
func step(input: Dictionary, dt: float, terrain: Terrain, tanks: Array) -> int:
	if not driver.alive:
		tank.idle(dt, terrain, tanks)
		return 0
	var may := (absf(tank.speed()) < 0.5 and not safe) if inside else can_enter()
	if not input.use:
		use_lock = false
		use_time = 0.0
	elif may and not use_lock:
		use_time += dt
	else:
		use_time = 0.0
	if use_time >= Defs.SWITCH_S:
		use_time = 0.0
		use_lock = true
		if inside:
			_climb_out(terrain, tanks)
		else:
			inside = true
	if not inside:
		tank.idle(dt, terrain, tanks)
		driver.step(input, dt, terrain, tanks)
		return 0
	var did := 0
	if safe:
		input = input.duplicate()
		input.fire = false
		input.mg = false
	if tank.step(input, dt, terrain, tanks):
		did |= FIRED
	if tank.step_mg(input.mg):
		did |= MG
	driver.pos = tank.pos
	return did

func _climb_out(terrain: Terrain, tanks: Array) -> void:
	var h := tank.half()
	for way: Vector3 in [Vector3(-h.x - 0.7, 0, 0.5), Vector3(h.x + 0.7, 0, 0.5), Vector3(0, 0, h.y + 0.7), Vector3(0, 0, -h.y - 0.7)]:
		var p := tank.pos + tank.basis * way
		var ok := not terrain.wall(p.x, p.z)
		for t: TankSim in tanks:
			ok = ok and not (t != tank and t.present and t.covers(p, 0.3))
		if ok:
			inside = false
			driver.vel = Vector3.ZERO
			driver.jump_lock = true
			driver.pos = Vector3(p.x, terrain.height(p.x, p.z), p.z)
			driver.yaw = tank.yaw
			driver.pitch = 0.0
			return

func save() -> Array:
	return [tank.save(), driver.pos, driver.yaw, driver.stance, driver.health, driver.alive, inside, use_time, use_lock, driver.vel, driver.jump_lock]

func restore(s: Array, terrain: Terrain) -> void:
	tank.restore(s[0], terrain)
	driver.pos = s[1]
	driver.yaw = s[2]
	driver.stance = s[3]
	driver.health = s[4]
	driver.alive = s[5]
	inside = s[6]
	use_time = s[7]
	use_lock = s[8]
	driver.vel = s[9]
	driver.jump_lock = s[10]
