class_name Grenade
## A thrown hand grenade. The server decides; every client moves its own copy the same way for the picture.

const FUSE := 3.5
const REACH: Array[float] = [35.0, 25.0, 14.0]      # longest throw standing, crouching, lying down

var id := 0
var owner := 0
var pos := Vector3.ZERO
var vel := Vector3.ZERO
var fuse := FUSE

## The speed that lands a throw at `to`, thrown up at 45 degrees; short if that is too far.
static func throw(from: Vector3, to: Vector3, stance: int) -> Vector3:
	var flat := Vector2(to.x - from.x, to.z - from.z)
	var far := clampf(flat.length(), 1.0, REACH[stance])
	var way := flat.normalized() if flat.length() > 0.1 else Vector2(0, -1)
	var most := REACH[stance] * Defs.GRAVITY
	var up := clampf(to.y - from.y, -20.0, far * 0.7)
	var v := sqrt(minf(Defs.GRAVITY * far * far / (far - up), most)) * sqrt(0.5)
	return Vector3(way.x * v, v, way.y * v)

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
