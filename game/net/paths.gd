class_name Paths
## Ways around forest, water, buildings and steep ground, for computer players. One grid per map, shared.

var grid := AStarGrid2D.new()
var step: float                    # metres a cell
var many: int
var tight := PackedByteArray()     # cells beside something solid

static func of(t: Terrain) -> Paths:
	if not t.has_meta("paths"):
		t.set_meta("paths", Paths.new(t))
	return t.get_meta("paths")

func _init(t: Terrain) -> void:
	many = (Terrain.N - 1) / 2
	step = t.cell * 2.0
	var shut := t.trees.duplicate()
	for i in shut.size():
		if t.ground[i] == Defs.DEEP:
			shut[i] = 1
	for b: Dictionary in t.buildings:
		for z in range(maxi(0, floori((b.pos.y - b.half.y) / t.cell)), mini(Terrain.N - 1, ceili((b.pos.y + b.half.y) / t.cell)) + 1):
			for x in range(maxi(0, floori((b.pos.x - b.half.x) / t.cell)), mini(Terrain.N - 1, ceili((b.pos.x + b.half.x) / t.cell)) + 1):
				shut[z * Terrain.N + x] = 1
	grid.region = Rect2i(0, 0, many, many)
	grid.cell_size = Vector2(step, step)
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	grid.update()
	var edge := ceili(6.0 / step)
	var n := Terrain.N
	for z in many:
		for x in many:
			var i := (z * 2 + 1) * n + x * 2 + 1
			if x < edge or z < edge or x >= many - edge or z >= many - edge or shut[i] or shut[i - 1] or shut[i + 1] or shut[i - n] or shut[i + n] or shut[i - n - 1] or shut[i - n + 1] or shut[i + n - 1] or shut[i + n + 1]:
				grid.set_point_solid(Vector2i(x, z))
				continue
			var slope := Vector2(t.heights[i + 1] - t.heights[i - 1], t.heights[i + n] - t.heights[i - n]).length() / step
			if slope > 0.55:
				grid.set_point_solid(Vector2i(x, z))
			else:
				grid.set_point_weight_scale(Vector2i(x, z), 1.0 / maxf(0.3, Defs.GROUND_SPEED[t.ground[i]]) + (slope - 0.2) * 8.0 * float(slope > 0.2))
	tight.resize(many * many)
	for z in many:                 # keep away from trees and walls where there is room
		for x in many:
			var c := Vector2i(x, z)
			if not grid.is_point_solid(c) and not (_open(c + Vector2i(1, 0)) and _open(c - Vector2i(1, 0)) and _open(c + Vector2i(0, 1)) and _open(c - Vector2i(0, 1))
					and _open(c + Vector2i(1, 1)) and _open(c - Vector2i(1, 1)) and _open(c + Vector2i(1, -1)) and _open(c + Vector2i(-1, 1))):
				tight[z * many + x] = 1
				grid.set_point_weight_scale(c, grid.get_point_weight_scale(c) + 4.0)

func _open(c: Vector2i) -> bool:
	return grid.is_in_boundsv(c) and not grid.is_point_solid(c)

func narrow(p: Vector3) -> bool:
	var c := cell(p)
	return tight[c.y * many + c.x] == 1

func cell(p: Vector3) -> Vector2i:
	return Vector2i(clampi(int(p.x / step), 0, many - 1), clampi(int(p.z / step), 0, many - 1))

func place(c: Vector2i) -> Vector3:
	return Vector3((c.x + 0.5) * step, 0, (c.y + 0.5) * step)

## The nearest cell a tank can stand on.
func near(c: Vector2i) -> Vector2i:
	if _open(c):
		return c
	for r in range(1, 40):
		var best := Vector2i(-1, -1)
		var far := INF
		for k in range(-r, r + 1):
			for q: Vector2i in [Vector2i(k, -r), Vector2i(k, r), Vector2i(-r, k), Vector2i(r, k)]:
				if _open(c + q) and q.length_squared() < far:
					far = q.length_squared()
					best = c + q
		if best.x >= 0:
			return best
	return c

## Points from one place to another, or as near as one can get.
func find(from: Vector3, to: Vector3, avoid: Array = []) -> PackedVector3Array:
	var out := PackedVector3Array()
	var was := {}
	for a: Vector3 in avoid:               # places where this player got stuck cost a lot, for this search only
		var c := cell(a)
		for z in range(-1, 2):
			for x in range(-1, 2):
				var q := c + Vector2i(x, z)
				if _open(q) and not was.has(q):
					was[q] = grid.get_point_weight_scale(q)
					grid.set_point_weight_scale(q, was[q] + 25.0)
	for c: Vector2i in grid.get_id_path(near(cell(from)), near(cell(to)), true):
		out.append(place(c))
	for q: Vector2i in was:
		grid.set_point_weight_scale(q, was[q])
	return out

## Is there room for a tank all along the straight line?
func straight(from: Vector3, to: Vector3) -> bool:
	var parts := ceili(from.distance_to(to) / step * 1.5)
	for i in range(1, parts + 1):
		var c := cell(from.lerp(to, float(i) / parts))
		if not _open(c) or tight[c.y * many + c.x]:
			return false
	return true
