class_name TankSim
## One tank's movement, turret, gun and part condition. Deterministic for a given
## input, so the client can run the same code to predict its own tank.

const TRACK_POWER_MIN_SPEED := 1.0

var id := 0
var team := 0
var kind := 0
var spec: Dictionary
var name := ""

var pos := Vector3.ZERO
var yaw := 0.0
var vl := 0.0                  # track speeds, m/s
var vr := 0.0
var turret := 0.0              # relative to hull, radians
var gun := 0.0                 # elevation relative to hull, radians
var hp := PackedFloat32Array()
var reload := 0.0
var shells := PackedInt32Array([0, 0, 0])
var shell_type := Defs.AP
var fired_type := Defs.AP      # type of the shell that just left the gun
var alive := false
var fire_time := -1.0          # seconds left of a fire; -1 = not burning
var basis := Basis.IDENTITY
var present := false           # on the map, whole or as a wreck
var items: Dictionary = {}     # upgrades fitted
var still := 0.0               # seconds since the tank last moved
var mg_wait := 0
var fix := PackedFloat32Array()  # repair progress per part, 0..1
var hold := Vector3.ZERO       # x, z, radius: the spawn zone in the buy phase; radius 0 = free

func setup(tank_kind: int) -> void:
	kind = clampi(tank_kind, 0, Defs.TANK_IDS.size() - 1)
	fit()

## Work out the tank's numbers from its class and the upgrades bought.
func fit() -> void:
	spec = Defs.tank(kind).duplicate(true)
	if items.has("front_plates"):
		spec.armor.front += 25
		spec.speed_kmh = [spec.speed_kmh[0] * 0.95, spec.speed_kmh[1] * 0.95]
	if items.has("track_links"):
		spec.armor.front += 10
	if items.has("sandbags"):
		spec.speed_kmh = [spec.speed_kmh[0] * 0.97, spec.speed_kmh[1] * 0.97]
	if items.has("side_skirts"):
		spec.armor.side += 15
	if items.has("long_gun"):
		spec.pen = [spec.pen[0] * 1.1, spec.pen[1] * 1.1]
	if items.has("loader"):
		spec.reload_s *= 0.85
	if items.has("tuning"):
		spec.power_kw *= 1.15
	if items.has("optics"):
		spec.sight_m *= 1.15

## The equipment others can see, as bits in the order of Defs.GEAR.
func gear() -> int:
	var bits := 0
	for i in Defs.GEAR.size():
		if items.has(Defs.GEAR[i]):
			bits |= 1 << i
	return bits

## Share of top speed left on this ground. Wide tracks sink in less.
func ground_speed(g: int) -> float:
	var v := Defs.GROUND_SPEED[g]
	return lerpf(v, 1.0, 0.35) if g in [Defs.MUD, Defs.SAND, Defs.SNOW] and items.has("wide_tracks") else v

func room_for_shells() -> int:
	return int(spec.max_shells) - shells[0] - shells[1] - shells[2]

## Place a fully repaired tank. Shells are kept, and armor-piercing is topped up to the free amount.
func spawn_at(t: Transform3D, terrain: Terrain) -> void:
	pos = t.origin
	yaw = t.basis.get_euler().y
	vl = 0.0
	vr = 0.0
	turret = 0.0
	gun = 0.0
	hp.resize(Defs.PARTS)
	hp.fill(100.0)
	fix.resize(Defs.PARTS)
	fix.fill(0.0)
	still = 0.0
	mg_wait = 0
	reload = 0.0
	shell_type = Defs.AP
	fire_time = -1.0
	shells[Defs.AP] = maxi(shells[Defs.AP], int(spec.shells[0]))
	alive = true
	present = true
	settle(terrain)

func part(i: int) -> int:
	return Defs.part_state(hp[i])

## Overall condition from 0 to 100 for the bar above the tank. Damage is kept for each part; this only sums it up.
## Hurt ammunition or a fire can end a tank that is otherwise whole, so they pull the bar down.
const WORTH: Array[float] = [0.09, 0.09, 0.16, 0.14, 0.07, 0.05, 0.04, 0.14, 0.22]
func condition() -> float:
	if not alive:
		return 0.0
	var sum := 0.0
	for i in Defs.PARTS:
		sum += hp[i] * WORTH[i]
	sum = minf(sum, hp[Defs.AMMO])
	return minf(sum, 100.0 * fire_time / Defs.FIRE_S) if fire_time >= 0.0 else sum

func speed() -> float:
	return (vl + vr) * 0.5

func settle(terrain: Terrain) -> void:
	var up := terrain.normal(pos.x, pos.z, 2.4)
	pos.y = terrain.height(pos.x, pos.z)
	var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
	var right := fwd.cross(up).normalized()
	basis = Basis(right, up, -(up.cross(right)).normalized())

func half() -> Vector2:
	return Vector2(spec.hull[0], spec.hull[2]) * 0.5

## An empty tank: it rolls to a stop and holds its turret.
func idle(dt: float, terrain: Terrain, others: Array) -> void:
	if alive:
		_drive(0.0, 0.0, dt, terrain, others)
		_rest(dt)
		reload = maxf(0.0, reload - dt)

func _rest(dt: float) -> void:
	still = 0.0 if absf(vl) > 0.05 or absf(vr) > 0.05 else minf(still + dt, 60.0)

## True when a machine-gun round leaves on this step.
func step_mg(trigger: bool) -> bool:
	mg_wait = maxi(0, mg_wait - 1)
	if not trigger or mg_wait > 0 or not alive or part(Defs.MG) == Defs.BROKEN:
		return false
	mg_wait = Defs.MG_TICKS * (2 if part(Defs.MG) == Defs.DAMAGED else 1)
	return true

## input: {throttle, steer: -1..1, aim: Vector3 world point, fire: bool, shell: int}
## Returns true if the gun fires on this step.
func step(input: Dictionary, dt: float, terrain: Terrain, others: Array) -> bool:
	if not alive:
		return false
	_rest(dt)
	_drive(input.throttle, input.steer, dt, terrain, others)
	_aim(input.aim, dt)
	if input.shell != shell_type and shells[input.shell] > 0:
		shell_type = input.shell
		reload = maxf(reload, reload_time() * (0.3 if items.has("ready_rack") else 0.6))
	reload = maxf(0.0, reload - dt)
	if input.fire and reload <= 0.0 and shells[shell_type] > 0 and part(Defs.GUN) != Defs.BROKEN:
		fired_type = shell_type
		shells[shell_type] -= 1
		reload = reload_time()
		if shells[shell_type] == 0:
			for t in 3:
				if shells[t] > 0:
					shell_type = t
					break
		return true
	return false

func reload_time() -> float:
	return spec.reload_s * (1.5 if part(Defs.AMMO) == Defs.DAMAGED else 1.0)

func _drive(throttle: float, steer: float, dt: float, terrain: Terrain, others: Array) -> void:
	var g := terrain.ground_at(pos.x, pos.z)
	var top: float = spec.speed_kmh[0 if throttle >= 0.0 else 1] / 3.6 * ground_speed(g)
	var width: float = spec.hull[0] * 0.85
	var fast: float = clampf(absf(speed()) / maxf(spec.speed_kmh[0] / 3.6, 0.1), 0.0, 1.0)
	var turn := deg_to_rad(spec.pivot_dps) * lerpf(1.0, 0.55, fast) * lerpf(0.55, 1.0, ground_speed(g)) * width * 0.5
	var steer_dir := -steer if throttle < -0.01 else steer   # like a car: S + D backs the tail to the right
	var want_l := throttle * top + steer_dir * turn
	var want_r := throttle * top - steer_dir * turn
	var uphill := basis.z.y * -1.0      # sine of the slope along the hull, + when nose up
	var speed_now := speed()
	var climb: float = uphill * signf(speed_now if absf(speed_now) > 0.2 else throttle)
	var too_steep := climb > sin(deg_to_rad(30.0))
	var driven := throttle != 0.0 or steer != 0.0
	vl = _track(vl, want_l, Defs.TRACK_L, driven, too_steep, uphill, g, dt)
	vr = _track(vr, want_r, Defs.TRACK_R, driven, too_steep, uphill, g, dt)
	var v := (vl + vr) * 0.5
	var w := (vr - vl) / width
	if absf(v) < 0.001 and absf(w) < 0.0005:
		vl = 0.0
		vr = 0.0
		return
	var new_yaw := wrapf(yaw + w * dt, -PI, PI)
	var mid := yaw + w * dt * 0.5
	var flat := sqrt(1.0 - uphill * uphill)
	var np := pos + Vector3(-sin(mid), 0, -cos(mid)) * v * flat * dt
	if _free(np, new_yaw, terrain, others):
		pos = np
		yaw = new_yaw
	elif _free(np, yaw, terrain, others):
		pos = np
	elif _free(pos, new_yaw, terrain, others):
		yaw = new_yaw
		vl -= v
		vr -= v
	else:
		vl *= 0.0
		vr *= 0.0
	settle(terrain)

func _track(v: float, want: float, p: int, driven: bool, too_steep: bool, uphill: float, g: int, dt: float) -> float:
	var state := part(p)
	if state == Defs.BROKEN:
		return move_toward(v, 0.0, 9.0 * dt)
	var mass: float = spec.mass_t * 1000.0 * 0.5
	var engine := part(Defs.ENGINE)
	var slope_acc := -Defs.GRAVITY * uphill
	var grip := Defs.GROUND_GRIP[g] * Defs.GRAVITY
	if state == Defs.DAMAGED:
		want *= 0.6
	if not driven or engine == Defs.BROKEN:
		# coasting: track drag slows the tank, and the parking brake holds slopes a tank can climb
		if absf(v) < 0.4 and absf(uphill) < 0.5:
			return 0.0
		return move_toward(v + slope_acc * dt, 0.0, (1.6 + absf(slope_acc) * (1.0 if absf(uphill) < 0.5 else 0.3)) * dt)
	var power: float = spec.power_kw * 1000.0 * 0.5 * (0.5 if engine == Defs.DAMAGED else 1.0)
	var push := minf(power / mass / maxf(absf(v), TRACK_POWER_MIN_SPEED), grip)
	if too_steep:
		push = 0.0
	var braking := v * want < 0.0 or absf(want) < absf(v)
	if braking:
		push = grip * 0.7
	# the engine must also carry the slope
	var room := maxf(0.0, push - maxf(0.0, -slope_acc * signf(want)))
	if room == 0.0:
		return v + slope_acc * dt * 0.7
	return move_toward(v, want, minf(room, 6.0 if braking else 4.0) * dt)

func corners(p: Vector3, a: float) -> PackedVector2Array:
	var h := half()
	var f := Vector2(-sin(a), -cos(a))
	var r := Vector2(-f.y, f.x)
	var c := Vector2(p.x, p.z)
	return PackedVector2Array([c + f * h.y + r * h.x, c + f * h.y - r * h.x, c - f * h.y - r * h.x, c - f * h.y + r * h.x])

func _blocked_points(p: Vector3, a: float, terrain: Terrain) -> int:
	var c := corners(p, a)
	var n := 0
	for i in 4:
		for k: float in [0.0, 0.5]:
			var q := c[i].lerp(c[(i + 1) % 4], k)
			if terrain.solid(q.x, q.y):
				n += 1
	return n

func _free(p: Vector3, a: float, terrain: Terrain, others: Array) -> bool:
	if hold.z > 0.0:
		var there := Vector2(p.x - hold.x, p.z - hold.y).length()
		if there > hold.z and there > Vector2(pos.x - hold.x, pos.z - hold.y).length():
			return false
	var n := _blocked_points(p, a, terrain)
	# never get wedged: a pose that is no worse than the current one is allowed
	if n > 0 and n >= _blocked_points(pos, yaw, terrain):
		return false
	for o: TankSim in others:
		if o == self or not o.present or o.pos.distance_squared_to(p) > 100.0:
			continue
		if rects_touch(corners(p, a), o.corners(o.pos, o.yaw)) and p.distance_squared_to(o.pos) <= pos.distance_squared_to(o.pos) + 0.00001:
			return false
	return true

static func rects_touch(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	for poly in [a, b]:
		for i in 2:
			var axis: Vector2 = (poly[i + 1] - poly[i]).orthogonal()
			var a0 := INF
			var a1 := -INF
			var b0 := INF
			var b1 := -INF
			for q in a:
				var d := axis.dot(q)
				a0 = minf(a0, d)
				a1 = maxf(a1, d)
			for q in b:
				var d := axis.dot(q)
				b0 = minf(b0, d)
				b1 = maxf(b1, d)
			if a1 < b0 or b1 < a0:
				return false
	return true

func turret_pivot() -> Vector3:      # local
	var ground_gap := 0.45
	return Vector3(0, ground_gap + spec.hull[1] + spec.turret[1] * 0.5, spec.turret_z)

func gun_dir() -> Vector3:
	return basis * (Basis(Vector3.UP, turret) * Vector3(0, sin(gun), -cos(gun)))

func muzzle() -> Vector3:
	var fwd := Basis(Vector3.UP, turret) * Vector3(0, sin(gun), -cos(gun))
	return pos + basis * (turret_pivot() + fwd * (spec.turret[2] * 0.5 + spec.barrel[0]))

func eye() -> Vector3:
	return pos + basis.y * (turret_pivot().y + spec.turret[1] * 0.5 + 0.35)

func _aim(point: Vector3, dt: float) -> void:
	var local := basis.transposed() * (point - pos) - turret_pivot()
	var flat := Vector2(local.x, local.z).length()
	if flat < 1.0:
		return
	# raise the gun for shell drop, so the shell lands on the spot under the pointer
	var t: float = flat / spec.muzzle_ms
	var want_pitch := atan2(local.y + 0.5 * Defs.GRAVITY * t * t, flat)
	var want_yaw := atan2(-local.x, -local.z)
	var ring := part(Defs.RING)
	var rate: float = deg_to_rad(spec.turret_dps) * [1.0, 0.5, 0.0][ring] * dt
	if items.has("power_traverse") and part(Defs.ENGINE) != Defs.BROKEN:
		rate *= 1.35
	var limit := deg_to_rad(spec.traverse_deg)
	if limit < PI:
		turret = move_toward(turret, clampf(want_yaw, -limit, limit), rate)
	else:
		turret = wrapf(turret + clampf(angle_difference(turret, want_yaw), -rate, rate), -PI, PI)
	gun = move_toward(gun, clampf(want_pitch, deg_to_rad(spec.elevation_deg[0]), deg_to_rad(spec.elevation_deg[1])), deg_to_rad(18.0) * dt)

func sight() -> float:
	return spec.sight_m * Defs.sight_scale * [1.0, 0.7, 0.4][part(Defs.OPTICS)] * (1.25 if still >= 3.0 and items.has("periscope") else 1.0)

## Where a part is, seen from above. Turret parts are worked on beside the turret.
func part_place(i: int) -> Vector3:
	var c := Vector3(0, 0, spec.turret_z)
	for box in Ballistics.outer_boxes(spec) + Ballistics.inner_boxes(spec):
		if box.part == i and not box.turret:
			c = box.c
			break
	return pos + basis * Vector3(c.x, 0, c.z)

## Is this point (from above) inside the hull, grown by a margin?
func covers(p: Vector3, margin := 0.0) -> bool:
	var q := basis.transposed() * (p - pos)
	var h := half()
	return absf(q.x) < h.x + margin and absf(q.z) < h.y + margin

## Full state, used for the owner's correction and for replaying predicted input.
func save() -> Array:
	return [pos, yaw, vl, vr, turret, gun, reload, shells.duplicate(), shell_type, hp.duplicate(), alive, fire_time, still, mg_wait]

func restore(s: Array, terrain: Terrain) -> void:
	pos = s[0]
	yaw = s[1]
	vl = s[2]
	vr = s[3]
	turret = s[4]
	gun = s[5]
	reload = s[6]
	shells = s[7].duplicate()
	shell_type = s[8]
	hp = s[9].duplicate()
	alive = s[10]
	fire_time = s[11]
	still = s[12]
	mg_wait = s[13]
	present = true
	settle(terrain)
