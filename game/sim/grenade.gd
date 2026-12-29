class_name Grenade
## A thrown hand grenade. The server decides; every client moves its own copy the same way for the picture.

const FUSE := 3.5
const SPEED: Array[float] = [18.0, 15.0, 9.0]      # standing, crouching, lying down

var id := 0
var owner := 0
var pos := Vector3.ZERO
var vel := Vector3.ZERO
var fuse := FUSE

## Thrown where the person looks, a little upward, and carried along by a run. About 40 m at most.
static func throw(dir: Vector3, stance: int, run := Vector3.ZERO) -> Vector3:
	return dir * SPEED[stance] + Vector3.UP * 2.5 + Vector3(run.x, 0, run.z) * 0.6

## Where to look so that a throw lands at `to`. For computer players and tests.
static func aim_for(from: Vector3, to: Vector3, stance: int) -> Vector3:
	var flat := Vector3(to.x - from.x, 0, to.z - from.z)
	var way := flat.normalized() if flat.length() > 0.1 else Vector3.FORWARD
	var up := -0.6
	while up < 0.78:
		var v := throw(way * cos(up) + Vector3.UP * sin(up), stance)
		var t := (v.y + sqrt(maxf(0.0, v.y * v.y + 2.0 * Defs.GRAVITY * (from.y - to.y)))) / Defs.GRAVITY
		if Vector2(v.x, v.z).length() * t >= flat.length():
			break
		up += 0.02
	return from + (way * cos(up) + Vector3.UP * sin(up)) * 100.0

func step(dt: float, terrain: Terrain, tanks: Array) -> void:
	fuse -= dt
	vel += Vector3.DOWN * Defs.GRAVITY * dt
	var move := vel * dt
	if _tank_in_way(move, tanks):
		if _tank_in_way(Vector3(move.x, 0, move.z), tanks):      # against its side
			vel = Vector3(-vel.x * 0.25, vel.y, -vel.z * 0.25)
		else:                                                      # on top of it
			vel = Vector3(vel.x * 0.5, -vel.y * 0.25, vel.z * 0.5)
		return
	var to := pos + move
	if terrain.inside_solid(to):
		var ground := terrain.height(to.x, to.z)
		if to.y >= ground and terrain.building_at(pos.x, pos.z) < 0:      # a wall
			vel = Vector3(-vel.x * 0.25, vel.y * 0.5, -vel.z * 0.25)
			return
		var n := Vector3.UP if to.y >= ground else terrain.normal(to.x, to.z)
		if to.y < ground:
			pos = Vector3(to.x, ground + 0.02, to.z)
		vel = vel.bounce(n)
		vel = (vel - n * vel.dot(n)) * 0.3 + n * vel.dot(n) * 0.25
		if vel.length() < 0.7:
			vel = Vector3.ZERO
		return
	pos = to

func _tank_in_way(move: Vector3, tanks: Array) -> bool:
	var far := move.length()
	if far < 0.0001:
		return false
	for t: TankSim in tanks:
		if t.present and t.pos.distance_squared_to(pos) < 144.0 and Ballistics.reach(t, pos, move / far, far) <= far:
			return true
	return false
