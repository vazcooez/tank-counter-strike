class_name DriverSim
## The driver outside the tank. Same rules on the server and in the player's own prediction.

enum { STAND, CROUCH, PRONE }
enum { LEGS, BODY, HEAD }
const RUN := 5.2
const SLOW: Array[float] = [2.4, 1.9, 0.8]       # walking quietly, crouched, crawling
const TALL: Array[float] = [1.75, 1.3, 0.4]
const JUMP := 4.3                 # metres a second upward: almost 1 m high
const GRIP := 45.0                # how fast the speed changes on the ground, and in the air
const AIR_GRIP := 8.0

var pos := Vector3.ZERO
var vel := Vector3.ZERO
var yaw := 0.0                    # where the person looks
var pitch := 0.0
var stance := STAND
var health := 100.0
var alive := false
var moving := false
var jump_lock := false            # the key must be let go before the next jump

func eye() -> Vector3:
	return pos + Vector3.UP * TALL[stance] * 0.92

func middle() -> Vector3:
	return pos + Vector3.UP * TALL[stance] * 0.55

func sight() -> float:
	return Defs.FOOT_SIGHT * Defs.sight_scale

## How far a pistol shot may stray, as an angle. `heat` comes from shots fired just before.
func spread(heat: float) -> float:
	return [0.006, 0.004, 0.003][stance] + heat + 0.03 * minf(1.0, Vector2(vel.x, vel.z).length() / RUN) + (0.06 if absf(vel.y) > 0.5 else 0.0)

## On foot, throttle is north (-z) and steer is east (+x): the client turns them with the view.
func step(input: Dictionary, dt: float, terrain: Terrain, tanks: Array) -> void:
	stance = input.stance
	var look: Vector3 = input.aim - eye()
	var level := Vector2(look.x, look.z).length()
	if level > 0.3:
		yaw = atan2(-look.x, -look.z)
		pitch = atan2(look.y, level)
	var ground := terrain.height(pos.x, pos.z)
	var standing := vel.y <= 0.0 and pos.y <= ground + 0.05
	if standing and input.jump and not jump_lock and stance == STAND:
		vel.y = JUMP
		standing = false
	jump_lock = input.jump
	var way := Vector3(input.steer, 0, -input.throttle).limit_length(1.0)
	var speed: float = RUN if stance == STAND and not input.walk else SLOW[stance]
	speed *= 0.6 if terrain.ground_at(pos.x, pos.z) in [Defs.MUD, Defs.SHALLOW, Defs.SNOW] else 1.0
	var flat := Vector3(vel.x, 0, vel.z)
	if standing or way != Vector3.ZERO:
		flat = flat.move_toward(way * speed, (GRIP if standing else AIR_GRIP) * dt)
	moving = flat.length() > 0.3
	if flat != Vector3.ZERO:
		var gone := flat * dt
		var went := Vector3.ZERO
		for part: Vector3 in [gone, Vector3(gone.x, 0, 0), Vector3(0, 0, gone.z)]:       # slide along what is in the way
			if part.length_squared() > 0.0 and _free(pos + part, terrain, tanks):
				went = part
				break
		pos += went
		flat = went / dt
	ground = terrain.height(pos.x, pos.z)
	var up := vel.y
	if standing and pos.y - ground < 0.4:
		pos.y = ground
		up = 0.0
	else:
		up -= Defs.GRAVITY * dt
		pos.y += up * dt
		if pos.y <= ground:
			pos.y = ground
			up = 0.0
	vel = Vector3(flat.x, up, flat.z)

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

## Where a bullet meets a person: [distance, LEGS, BODY or HEAD], or [] for a miss.
static func meets(from: Vector3, dir: Vector3, far: float, at: Vector3, facing: float, how: int) -> Array:
	var along := (at + Vector3.UP - from).dot(dir)
	if along < -2.0 or along > far + 2.0 or (from + dir * along).distance_squared_to(at + Vector3.UP) > 6.0:
		return []
	var front := Vector3(-sin(facing), 0, -cos(facing))
	var shapes: Array       # [zone, one end, other end, radius]
	match how:
		STAND: shapes = [[HEAD, Vector3.UP * 1.62, Vector3.UP * 1.68, 0.16], [BODY, Vector3.UP * 0.95, Vector3.UP * 1.36, 0.26], [LEGS, Vector3.UP * 0.15, Vector3.UP * 0.8, 0.2]]
		CROUCH: shapes = [[HEAD, Vector3.UP * 1.22 + front * 0.18, Vector3.UP * 1.27 + front * 0.18, 0.16], [BODY, Vector3.UP * 0.6, Vector3.UP * 0.98 + front * 0.1, 0.27], [LEGS, Vector3.UP * 0.12, Vector3.UP * 0.45, 0.24]]
		_: shapes = [[HEAD, Vector3.UP * 0.2 + front * 1.62, Vector3.UP * 0.2 + front * 1.68, 0.16], [BODY, Vector3.UP * 0.18 + front * 0.95, Vector3.UP * 0.18 + front * 1.4, 0.22], [LEGS, Vector3.UP * 0.16 + front * 0.1, Vector3.UP * 0.16 + front * 0.8, 0.17]]
	var best := []
	for s: Array in shapes:
		var two := Geometry3D.get_closest_points_between_segments(from, from + dir * far, at + s[1], at + s[2])
		var gap := two[0].distance_to(two[1])
		if gap < s[3]:
			var d := maxf(0.0, from.distance_to(two[0]) - sqrt(s[3] * s[3] - gap * gap))
			if best.is_empty() or d < best[0]:
				best = [d, s[0]]
	return best
