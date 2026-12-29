class_name Ballistics
## Shell flight and what a shell does to the tank it meets.

## Damage of a shell that goes straight through the stored ammunition: an armor-piercing one destroys the tank at once.
## Tungsten, or an armor-piercing shell against wet stowage, needs a second hit.
const AMMO_HIT := 130.0

class Shell:
	var id: int
	var owner: int
	var type: int
	var pos: Vector3
	var vel: Vector3
	var pen: Array          # [at 100 m, at 500 m]
	var travelled := 0.0
	var factor := 1.0       # share of penetration left after a ricochet or an outside part
	var bounces := 0
	var life := 6.0

	func penetration() -> float:
		var slope: float = (pen[1] - pen[0]) / 400.0
		return maxf(pen[1] * 0.5, pen[0] + slope * (travelled - 100.0)) * factor

## Boxes in hull space: {part or -1 for armor, centre, half, turret: bool}
static func outer_boxes(s: Dictionary) -> Array[Dictionary]:
	var w: float = s.hull[0]
	var h: float = s.hull[1]
	var l: float = s.hull[2]
	var tw: float = s.turret[0] * 0.5
	var th: float = s.turret[1] * 0.5
	var tl: float = s.turret[2] * 0.5
	var track := w * 0.085
	return [
		{"part": -1, "c": Vector3(0, 0.45 + h * 0.5, 0), "h": Vector3(w * 0.5 - track * 2.0, h * 0.5, l * 0.47), "turret": false},
		{"part": Defs.TRACK_L, "c": Vector3(-w * 0.5 + track, 0.48, 0), "h": Vector3(track, 0.48, l * 0.5), "turret": false},
		{"part": Defs.TRACK_R, "c": Vector3(w * 0.5 - track, 0.48, 0), "h": Vector3(track, 0.48, l * 0.5), "turret": false},
		{"part": -2, "c": Vector3.ZERO, "h": Vector3(tw, th, tl), "turret": true},
		{"part": Defs.GUN, "c": Vector3(0, 0, -tl - s.barrel[0] * 0.5), "h": Vector3(0.12, 0.12, s.barrel[0] * 0.5), "turret": true},
		{"part": Defs.OPTICS, "c": Vector3(tw * 0.4, th + 0.14, -tl * 0.2), "h": Vector3(0.2, 0.14, 0.2), "turret": true},
		{"part": Defs.MG, "c": Vector3(tw * 0.5, 0, -tl - 0.22), "h": Vector3(0.1, 0.1, 0.22), "turret": true},
	]

static func inner_boxes(s: Dictionary) -> Array[Dictionary]:
	var w: float = s.hull[0]
	var h: float = s.hull[1]
	var l: float = s.hull[2]
	return [
		{"part": Defs.ENGINE, "c": Vector3(0, 0.45 + h * 0.45, l * 0.32), "h": Vector3(w * 0.24, h * 0.36, l * 0.13), "turret": false},
		{"part": Defs.FUEL, "c": Vector3(w * 0.21, 0.45 + h * 0.4, l * 0.1), "h": Vector3(w * 0.09, h * 0.3, l * 0.08), "turret": false},
		{"part": Defs.AMMO, "c": Vector3(-w * 0.18, 0.45 + h * 0.35, -l * 0.06), "h": Vector3(w * 0.11, h * 0.25, l * 0.09), "turret": false},
		{"part": Defs.RING, "c": Vector3(0, 0.45 + h * 0.96, s.turret_z), "h": Vector3(s.turret[0] * 0.42, 0.1, s.turret[0] * 0.42), "turret": false},
		{"part": Defs.GUN, "c": Vector3(0, 0, -s.turret[2] * 0.25), "h": Vector3(0.22, 0.2, s.turret[2] * 0.2), "turret": true},
	]

## Slab test. Returns [entry t, exit t, entry normal] with t along `d`, or [] on a miss.
static func ray_box(o: Vector3, d: Vector3, c: Vector3, h: Vector3) -> Array:
	var t0 := -INF
	var t1 := INF
	var n := Vector3.ZERO
	for a in 3:
		var p := o[a] - c[a]
		if absf(d[a]) < 1e-9:
			if absf(p) > h[a]:
				return []
			continue
		var x := (-h[a] * signf(d[a]) - p) / d[a]
		var y := (h[a] * signf(d[a]) - p) / d[a]
		if x > t0:
			t0 = x
			n = Vector3.ZERO
			n[a] = -signf(d[a])
		t1 = minf(t1, y)
	return [t0, t1, n] if t0 <= t1 and t1 >= 0.0 else []

static func _ray_tank(tank: TankSim, box: Dictionary, o: Vector3, d: Vector3) -> Array:
	if not box.turret:
		return ray_box(o, d, box.c, box.h)
	var r := Basis(Vector3.UP, tank.turret)
	if box.part == Defs.GUN and box.h.z > 0.9:
		r = r * Basis(Vector3.RIGHT, tank.gun)
	var q := ray_box(r.transposed() * (o - tank.turret_pivot()), r.transposed() * d, box.c, box.h)
	if not q.is_empty():
		q[2] = r * q[2]
	return q

static func _face_armor(tank: TankSim, n: Vector3, on_turret: bool) -> float:
	var m := Basis(Vector3.UP, tank.turret).transposed() * n if on_turret else n
	var a: Dictionary = tank.spec.armor
	if absf(m.y) > 0.7:
		return a.rear * 0.5
	if m.z < -0.7:
		return a.front
	return a.rear if m.z > 0.7 else a.side

## Test a shell's path for this step against one tank.
## Returns {} or {t, result, pos, normal, parts: {part: damage}, done: bool, vel}
static func hit_tank(shell: Shell, step: Vector3, tank: TankSim, rng: RandomNumberGenerator) -> Dictionary:
	var length := step.length()
	var inv := tank.basis.transposed()
	var o := inv * (shell.pos - tank.pos)
	var d := inv * (step / length)
	var closest := (Vector3(0, 1.2, 0) - o).dot(d)
	if closest < -9.0 or closest > length + 9.0 or (o + d * clampf(closest, 0.0, length)).distance_to(Vector3(0, 1.2, 0)) > 9.0:
		return {}
	var hits: Array = []
	for box in outer_boxes(tank.spec):
		var q := _ray_tank(tank, box, o, d)
		if not q.is_empty() and q[0] >= 0.0 and q[0] <= length:
			hits.append([q[0], box.part, q[2]])
	if hits.is_empty():
		return {}
	hits.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var out := {"t": hits[0][0], "result": Defs.HIT_OUTSIDE, "pos": shell.pos + step / length * hits[0][0], "normal": tank.basis * hits[0][2], "parts": {}, "done": true}
	if not tank.alive:                # a wreck only stops the shell
		out.result = Defs.HIT_STOPPED
		return out
	var base: float = rng.randf_range(55.0, 85.0) * (0.7 if shell.type == Defs.TUNGSTEN else 1.0)
	if shell.type == Defs.HE:
		_blast(tank, o + d * hits[0][0], 1.9, out.parts, rng)
		if not out.parts.is_empty():
			return out
	for hit: Array in hits:
		if hit[0] > hits[0][0] + 1.5:
			break                         # spent before it reaches the far side
		if hit[1] >= 0:
			if shell.type != Defs.HE:
				out.parts[hit[1]] = base * soften(tank, hit[1])
			shell.factor *= 0.8           # the part takes some energy, the shell carries on
			continue
		var t: float = hit[0]
		out.t = t
		out.pos = shell.pos + step / length * t
		out.normal = tank.basis * hit[2]
		var cosine := clampf(-d.dot(hit[2]), 0.01, 1.0)
		if shell.type != Defs.HE and cosine < cos(deg_to_rad(70.0)):
			out.result = Defs.HIT_RICOCHET
			out.done = shell.bounces >= 2
			out.vel = shell.vel.bounce(out.normal) * 0.55
			return out
		var pen := 25.0 if shell.type == Defs.HE else shell.penetration() * rng.randf_range(0.9, 1.1)
		if pen < _face_armor(tank, hit[2], hit[1] == -2) / cosine:
			out.result = Defs.HIT_STOPPED
			return out
		out.result = Defs.HIT_PIERCED
		for box in inner_boxes(tank.spec):
			var grown := box.duplicate()
			grown.h = box.h + Vector3.ONE * 0.1        # fragments travel beside the shell
			var q := _ray_tank(tank, grown, o, d)
			if not q.is_empty() and q[1] > t and q[0] < t + 3.5:
				var harm := base
				if box.part == Defs.AMMO:
					var straight := _ray_tank(tank, box, o, d)
					if not straight.is_empty() and straight[1] > t and straight[0] < t + 3.5:
						harm = AMMO_HIT * (0.7 if shell.type == Defs.TUNGSTEN else 1.0)
				out.parts[box.part] = maxf(out.parts.get(box.part, 0.0), harm * soften(tank, box.part))
		return out
	return out

## High-explosive damage to outside parts near a point in hull space.
static func _blast(tank: TankSim, at: Vector3, radius: float, parts: Dictionary, rng: RandomNumberGenerator) -> void:
	for box in outer_boxes(tank.spec):
		if box.part < 0:
			continue
		var p := at
		if box.turret:
			p = Basis(Vector3.UP, tank.turret).transposed() * (at - tank.turret_pivot())
		var gap := (p - p.clamp(box.c - box.h, box.c + box.h)).length()
		if gap < radius:
			parts[box.part] = rng.randf_range(45.0, 70.0) * (1.0 - 0.6 * gap / radius) * soften(tank, box.part) * (0.6 if tank.items.has("sandbags") else 1.0)

## Share of the damage a part takes: some equipment protects it.
static func soften(tank: TankSim, part: int) -> float:
	if part <= Defs.TRACK_R:
		return 1.0 / 1.4 if tank.items.has("strong_tracks") else 1.0
	if part == Defs.AMMO:
		return 1.0 / 1.5 if tank.items.has("wet_stowage") else 1.0
	if part == Defs.FUEL:
		return 1.0 / 1.5 if tank.items.has("fuel_seal") else 1.0
	return 1.0

## Distance along a ray to a tank's outside, or INF. Wrecks count.
static func reach(tank: TankSim, from: Vector3, dir: Vector3, far: float) -> float:
	var mid := tank.pos + Vector3.UP * 1.2 - from
	var along := mid.dot(dir)
	if along < -9.0 or along > far + 9.0 or (mid - dir * along).length_squared() > 81.0:
		return INF
	var inv := tank.basis.transposed()
	var best := INF
	for box in outer_boxes(tank.spec):
		var q := _ray_tank(tank, box, inv * (from - tank.pos), inv * dir)
		if not q.is_empty() and q[0] >= 0.0 and q[0] <= far:
			best = minf(best, q[0])
	return best

static func blast_world(tank: TankSim, at: Vector3, rng: RandomNumberGenerator) -> Dictionary:
	var parts := {}
	_blast(tank, tank.basis.transposed() * (at - tank.pos), 2.5, parts, rng)
	return parts
