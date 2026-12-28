class_name Terrain
## Ground heights, ground types and solid obstacles for one map. No rendering here.

const N := 513
var slug: String
var info: Dictionary
var size: float
var cell: float
var heights := PackedFloat32Array()
var ground: PackedByteArray
var trees: PackedByteArray
var buildings: Array[Dictionary] = []   # {pos: Vector2 centre, half: Vector2, base, top}
var bushes := PackedByteArray()         # cells with a bush: it hides, but does not stop anyone
var _bgrid: Dictionary = {}             # 32 m cell -> building indices

static func load_map(map_slug: String) -> Terrain:
	var t := Terrain.new()
	t.slug = map_slug
	var dir := "res://maps/%s/" % map_slug
	t.info = JSON.parse_string(FileAccess.get_file_as_string(dir + "map.json"))
	t.size = t.info.size_m
	t.cell = t.size / (N - 1)
	var raw := FileAccess.get_file_as_bytes(dir + "terrain.bin")
	assert(raw.size() == N * N * 4)
	t.heights.resize(N * N)
	var k: float = t.info.height_range_m / 65535.0
	for i in N * N:
		t.heights[i] = raw.decode_u16(i * 2) * k
	t.ground = raw.slice(N * N * 2, N * N * 3)
	t.trees = raw.slice(N * N * 3)
	for b: Dictionary in t.info.buildings:
		var c := Vector2(b.x, b.y)
		var half := Vector2(b.width, b.length) * 0.5
		var base := INF
		for s: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1), Vector2.ZERO]:
			base = minf(base, t.height(c.x + s.x * half.x, c.y + s.y * half.y))
		var idx := t.buildings.size()
		t.buildings.append({"pos": c, "half": half, "base": base, "top": t.height(c.x, c.y) + float(b.height)})
		for gx in range(int((c.x - half.x - 8) / 32), int((c.x + half.x + 8) / 32) + 1):
			for gy in range(int((c.y - half.y - 8) / 32), int((c.y + half.y + 8) / 32) + 1):
				var key := Vector2i(gx, gy)
				if not t._bgrid.has(key):
					t._bgrid[key] = []
				t._bgrid[key].append(idx)
	t._plant()
	return t

## Bushes grow in grass near the edge of a wood. The same rule gives the same bushes on every PC.
func _plant() -> void:
	bushes.resize(N * N)
	for j in range(3, N - 3):
		for i in range(3, N - 3):
			var o := j * N + i
			if ground[o] != Defs.GRASS or trees[o] != 0:
				continue
			var h := ((i * 73856093) ^ (j * 19349663)) & 0xffff
			if h % 11 != 0 or building_at(i * cell, j * cell) >= 0:
				continue
			if trees[o - 3] or trees[o + 3] or trees[o - 3 * N] or trees[o + 3 * N] or h % 13 == 0:
				bushes[o] = 1
	for c: Array in [info.spawns.red, info.spawns.blue]:
		var r := int(65.0 / cell)
		for j in range(maxi(0, int(c[1] / cell) - r), mini(N, int(c[1] / cell) + r)):
			for i in range(maxi(0, int(c[0] / cell) - r), mini(N, int(c[0] / cell) + r)):
				bushes[j * N + i] = 0

## Is there a bush within a few metres?
func bush_at(x: float, z: float) -> bool:
	var o := _index(x, z)
	return bushes.size() > 0 and o > N and o < N * (N - 1) and (bushes[o] | bushes[o - 1] | bushes[o + 1] | bushes[o - N] | bushes[o + N]) != 0

## A tank drives here: the bush under it is gone. Returns its cell, or -1.
func crush(x: float, z: float) -> int:
	var o := _index(x, z)
	if bushes.size() == 0 or bushes[o] == 0:
		return -1
	bushes[o] = 0
	return o

func height(x: float, z: float) -> float:
	var fx := clampf(x / cell, 0.0, N - 1.001)
	var fz := clampf(z / cell, 0.0, N - 1.001)
	var i := int(fx)
	var j := int(fz)
	fx -= i
	fz -= j
	var o := j * N + i
	return lerpf(lerpf(heights[o], heights[o + 1], fx), lerpf(heights[o + N], heights[o + N + 1], fx), fz)

func normal(x: float, z: float, reach := 2.0) -> Vector3:
	return Vector3(height(x - reach, z) - height(x + reach, z), 2.0 * reach, height(x, z - reach) - height(x, z + reach)).normalized()

func _index(x: float, z: float) -> int:
	return clampi(roundi(z / cell), 0, N - 1) * N + clampi(roundi(x / cell), 0, N - 1)

func ground_at(x: float, z: float) -> int:
	return ground[_index(x, z)]

func tree_at(x: float, z: float) -> bool:
	return trees[_index(x, z)] != 0

## True if a tank cannot stand on this point.
func solid(x: float, z: float) -> bool:
	if x < 4.0 or z < 4.0 or x > size - 4.0 or z > size - 4.0:
		return true
	var i := _index(x, z)
	if trees[i] != 0 or ground[i] == Defs.DEEP:
		return true
	return building_at(x, z) >= 0

## True if a person cannot stand here. People can walk between trees.
func wall(x: float, z: float) -> bool:
	return x < 4.0 or z < 4.0 or x > size - 4.0 or z > size - 4.0 or ground_at(x, z) == Defs.DEEP or building_at(x, z) >= 0

func building_at(x: float, z: float) -> int:
	for idx: int in _bgrid.get(Vector2i(int(x / 32), int(z / 32)), []):
		var b := buildings[idx]
		if absf(x - b.pos.x) < b.half.x and absf(z - b.pos.y) < b.half.y:
			return idx
	return -1

func inside_solid(p: Vector3) -> bool:
	if p.y < height(p.x, p.z):
		return true
	var b := building_at(p.x, p.z)
	return b >= 0 and p.y < buildings[b].top

## First point where a segment meets ground or a building; Vector3.INF if clear.
func raycast(from: Vector3, to: Vector3) -> Vector3:
	var steps := maxi(1, ceili(from.distance_to(to) / 2.0))
	var last := from
	for i in range(1, steps + 1):
		var p := from.lerp(to, float(i) / steps)
		if inside_solid(p):
			for _k in 5:
				var m := (last + p) * 0.5
				if inside_solid(m):
					p = m
				else:
					last = m
			return p
		last = p
	return Vector3.INF

const TREE_TOP := 7.0
## Can an eye at `a` see point `b`? Ground, buildings and more than 12 m of forest block it.
func line_of_sight(a: Vector3, b: Vector3) -> bool:
	var dist := a.distance_to(b)
	var steps := maxi(1, ceili(dist / 4.0))
	var wood := 0.0
	for i in range(1, steps):
		var p := a.lerp(b, float(i) / steps)
		var h := height(p.x, p.z)
		if p.y < h:
			return false
		if p.y < h + TREE_TOP and tree_at(p.x, p.z):
			wood += dist / steps
			if wood > 12.0:
				return false
		var hit := building_at(p.x, p.z)
		if hit >= 0 and p.y < buildings[hit].top:
			return false
	return true

func spawn(team: int, slot: int) -> Transform3D:
	var c: Array = info.spawns["red" if team == 0 else "blue"]
	var dir := 1.0 if team == 0 else -1.0
	# 20 places: 4 columns of 5, 13 m apart, all inside the cleared 60 m circle
	var x: float = c[0] + dir * (18.0 - 13.0 * (slot % 20 / 5))
	var z: float = c[1] + 13.0 * (slot % 5 - 2)
	return Transform3D(Basis(Vector3.UP, -dir * PI / 2), Vector3(x, height(x, z), z))
