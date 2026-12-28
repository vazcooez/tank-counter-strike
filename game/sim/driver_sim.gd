class_name DriverSim
## The driver outside the tank. Same rules on the server and in the player's own prediction.

enum { STAND, CROUCH, PRONE }
const WALK: Array[float] = [2.6, 1.5, 0.7]
const SPRINT := 5.4
const TALL: Array[float] = [1.75, 1.15, 0.4]

var pos := Vector3.ZERO
var yaw := 0.0
var stance := STAND
var health := 100.0
var alive := false
var moving := false

func eye() -> Vector3:
	return pos + Vector3.UP * TALL[stance] * 0.92

func middle() -> Vector3:
	return pos + Vector3.UP * TALL[stance] * 0.55

func sight() -> float:
	return Defs.FOOT_SIGHT * Defs.sight_scale

## On foot, throttle is north (-z) and steer is east (+x): the client turns them with the camera.
func step(input: Dictionary, dt: float, terrain: Terrain, tanks: Array) -> void:
	stance = input.stance
	var way := Vector3(input.steer, 0, -input.throttle).limit_length(1.0)
	moving = way.length() > 0.1
	if not moving:
		return
	yaw = atan2(-way.x, -way.z)
	var speed: float = SPRINT if input.sprint and stance == STAND else WALK[stance]
	var g := terrain.ground_at(pos.x, pos.z)
	speed *= 0.6 if g in [Defs.MUD, Defs.SHALLOW, Defs.SNOW] else 1.0
	var gone := way * speed * dt
	for part: Vector3 in [gone, Vector3(gone.x, 0, 0), Vector3(0, 0, gone.z)]:
		if part.length_squared() > 0.0 and _free(pos + part, terrain, tanks):
			pos += part
			break
	pos.y = terrain.height(pos.x, pos.z)

func _free(p: Vector3, terrain: Terrain, tanks: Array) -> bool:
	if terrain.wall(p.x, p.z) and not terrain.wall(pos.x, pos.z):
		return false
	var rise := terrain.height(p.x, p.z) - pos.y
	if rise > 1.2 * Vector2(p.x - pos.x, p.z - pos.z).length():       # steeper than 50 degrees
		return false
	for t: TankSim in tanks:
		if t.present and t.pos.distance_squared_to(p) < 64.0 and t.covers(p, 0.25) and p.distance_squared_to(t.pos) < pos.distance_squared_to(t.pos):
			return false
	return true
