class_name TerrainView
extends Node3D
## Ground mesh, forests and buildings for one map.

const CHUNK := 64
const TREE_FAR := 200.0             # from here on a group of trees is drawn in a simple form
var material: ShaderMaterial
var terrain: Terrain
var _bush: Dictionary = {}         # cell -> [multimesh, index]
var rng := RandomNumberGenerator.new()

const CONIFER := ["frozen_lake", "mountain_pass", "deep_forest"]

func build(t: Terrain) -> void:
	terrain = t
	rng.seed = hash(t.slug)
	_material()
	for cz in range(0, Terrain.N - 1, CHUNK):
		for cx in range(0, Terrain.N - 1, CHUNK):
			_chunk(cx, cz)
	_trees()
	_bushes()
	_buildings()
	_scenery()

func _material() -> void:
	var images: Array[Image] = []
	for n: String in ["road", "grass", "mud", "sand", "snow", "rock"]:
		var im: Image = (load("res://textures/%s.jpg" % n) as Texture2D).get_image()
		if im.is_compressed():
			im.decompress()
		im.convert(Image.FORMAT_RGB8)
		im.generate_mipmaps()
		images.append(im)
	var layers := Texture2DArray.new()
	layers.create_from_images(images)
	material = ShaderMaterial.new()
	material.shader = load("res://shaders/terrain.gdshader")
	material.set_shader_parameter("layers", layers)
	material.set_shader_parameter("ground_map", ImageTexture.create_from_image(Image.create_from_data(Terrain.N, Terrain.N, false, Image.FORMAT_R8, terrain.ground)))
	material.set_shader_parameter("noise", noise_texture())
	material.set_shader_parameter("map_size", terrain.size)

static func noise_texture() -> Texture2D:
	var n := FastNoiseLite.new()
	n.frequency = 0.02
	n.fractal_octaves = 4
	var im := n.get_seamless_image(256, 256)
	im.generate_mipmaps()
	return ImageTexture.create_from_image(im)

func _chunk(cx: int, cz: int) -> void:
	var w := CHUNK + 1
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	verts.resize(w * w)
	norms.resize(w * w)
	var c := terrain.cell
	var h := terrain.heights
	var last := Terrain.N - 1
	for j in w:
		for i in w:
			var x := cx + i
			var z := cz + j
			var o := z * Terrain.N + x
			verts[j * w + i] = Vector3(x * c, h[o], z * c)
			var l := h[o - 1] if x > 0 else h[o]
			var r := h[o + 1] if x < last else h[o]
			var u := h[o - Terrain.N] if z > 0 else h[o]
			var d := h[o + Terrain.N] if z < last else h[o]
			norms[j * w + i] = Vector3(l - r, 2.0 * c, u - d).normalized()
	var idx := PackedInt32Array()
	idx.resize(CHUNK * CHUNK * 6)
	var k := 0
	for j in CHUNK:
		for i in CHUNK:
			var a := j * w + i
			for v: int in [a, a + 1, a + w, a + 1, a + w + 1, a + w]:
				idx[k] = v
				k += 1
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	add_child(node)

func _blob(st: SurfaceTool, at: Vector3, radius: Vector3, tone: Color, rings: int, sides: int) -> void:
	var pts: Array = []
	for r in rings + 1:
		var row := []
		var phi := PI * r / rings
		for s in sides:
			var a := TAU * s / sides + r * 0.4
			var bump := rng.randf_range(0.78, 1.18)
			row.append(at + Vector3(sin(phi) * cos(a), cos(phi), sin(phi) * sin(a)) * radius * bump)
		pts.append(row)
	for r in rings:
		for s in sides:
			var q: Array = [pts[r][s], pts[r][(s + 1) % sides], pts[r + 1][(s + 1) % sides], pts[r + 1][s]]
			for v: int in [0, 2, 1, 0, 3, 2]:
				var p: Vector3 = q[v]
				var shade := clampf(0.55 + 0.5 * (p.y - at.y + radius.y) / (2.0 * radius.y), 0.45, 1.05)
				st.set_color(Color(tone.r * shade, tone.g * shade, tone.b * shade, 1.0))
				st.set_normal(((p - at) / radius).normalized())
				st.add_vertex(p)

## far: the same tree with a tenth of the triangles.
func _tree_mesh(conifer: bool, snow: bool, far := false) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bark := Color(0.17, 0.12, 0.08, 0.0)      # alpha 0 = not a leaf
	for s in 0 if far else 5:
		var a := TAU * s / 5
		var b := TAU * (s + 1) / 5
		var q := [Vector3(cos(a) * 0.24, -0.6, sin(a) * 0.24), Vector3(cos(b) * 0.24, -0.6, sin(b) * 0.24), Vector3(cos(b) * 0.12, 4, sin(b) * 0.12), Vector3(cos(a) * 0.12, 4, sin(a) * 0.12)]
		for v: int in [0, 2, 1, 0, 3, 2]:
			st.set_color(bark)
			st.set_normal(Vector3(cos(a), 0, sin(a)))
			st.add_vertex(q[v])
	if conifer:
		var green := Color(0.62, 0.68, 0.70) if snow else Color(0.10, 0.18, 0.09)
		var sides := 5 if far else 9
		for layer in range(0, 5, 2 if far else 1):
			var y0 := 1.2 + layer * 1.5
			var r0 := 2.1 - layer * 0.38
			for s in sides:
				var a := TAU * s / sides + layer
				var b := TAU * (s + 1) / sides + layer
				var ra := r0 * rng.randf_range(0.8, 1.15)
				var tri := [Vector3(cos(a) * ra, y0 - 0.25, sin(a) * ra), Vector3(0, y0 + (3.6 if far and layer < 4 else 2.5), 0), Vector3(cos(b) * r0, y0, sin(b) * r0)]
				for v in 3:
					var k := 1.15 if v == 1 else rng.randf_range(0.6, 0.85)
					st.set_color(Color(green.r * k, green.g * k, green.b * k, 1.0))
					st.set_normal(Vector3(cos((a + b) / 2), 0.8, sin((a + b) / 2)).normalized())
					st.add_vertex(tri[v])
	elif far:
		_blob(st, Vector3(0, 4.7, 0), Vector3(2.35, 2.2, 2.35), Color(0.20, 0.27, 0.10), 4, 6)
	else:
		var green := Color(0.20, 0.27, 0.10)
		_blob(st, Vector3(0, 5.2, 0), Vector3(1.9, 1.8, 1.9), green, 6, 9)
		for k in 5:
			var a := TAU * k / 5 + 0.5
			_blob(st, Vector3(cos(a) * 1.35, rng.randf_range(3.5, 4.5), sin(a) * 1.35), Vector3.ONE * rng.randf_range(1.1, 1.5), green * rng.randf_range(0.8, 1.2), 5, 8)
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/tree.gdshader")
	st.set_material(m)
	return st.commit()

func _trees() -> void:
	var conifer := terrain.slug in CONIFER
	var snow := terrain.slug == "frozen_lake"
	var meshes := [_tree_mesh(conifer, snow), _tree_mesh(conifer, snow)]
	var simple := _tree_mesh(conifer, snow, true)
	var spots: Dictionary = {}         # [chunk, variant] -> transforms
	var gap := 5.6
	var n := int(terrain.size / gap)
	for j in n:
		for i in n:
			var x := (i + rng.randf_range(0.1, 0.9)) * gap
			var z := (j + rng.randf_range(0.1, 0.9)) * gap
			if not terrain.tree_at(x, z):
				# thin hedgerows fall between the sample points: look a little around
				x = roundf(x / terrain.cell) * terrain.cell
				z = roundf(z / terrain.cell) * terrain.cell
				var found := false
				for d: Vector2 in [Vector2(terrain.cell, 0), Vector2(-terrain.cell, 0), Vector2(0, terrain.cell), Vector2(0, -terrain.cell)]:
					if terrain.tree_at(x + d.x, z + d.y):
						x += d.x
						z += d.y
						found = true
						break
				if not found:
					continue
			var s := rng.randf_range(0.75, 1.25)
			var t := Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * rng.randf_range(0.85, 1.15), s)), Vector3(x, terrain.height(x, z), z))
			var key := [int(x / 125), int(z / 125), rng.randi() % 2]
			if not spots.has(key):
				spots[key] = []
			spots[key].append(t)
	for key: Array in spots:
		var low := INF                 # both forms get the same box, so that they change places exactly
		var high := -INF
		for t: Transform3D in spots[key]:
			low = minf(low, t.origin.y)
			high = maxf(high, t.origin.y + 11.0)
		for far: bool in [false, true]:
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = simple if far else meshes[key[2]]
			mm.instance_count = spots[key].size()
			for i in mm.instance_count:
				mm.set_instance_transform(i, spots[key][i])
			var node := MultiMeshInstance3D.new()
			node.multimesh = mm
			node.custom_aabb = AABB(Vector3(key[0] * 125.0 - 3.0, low, key[1] * 125.0 - 3.0), Vector3(131, high - low, 131))
			if far:
				node.visibility_range_begin = TREE_FAR
			else:
				node.visibility_range_end = TREE_FAR
			add_child(node)

func _bushes() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var green := Color(0.24, 0.29, 0.11) if not terrain.slug in ["frozen_lake"] else Color(0.55, 0.58, 0.55)
	for k in 4:
		_blob(st, Vector3(cos(k * 1.7) * 0.6, 0.5 + 0.12 * k, sin(k * 1.7) * 0.6), Vector3(0.95, 0.75, 0.95), green * rng.randf_range(0.8, 1.15), 4, 7)
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/tree.gdshader")
	st.set_material(m)
	var mesh := st.commit()
	var spots := {}
	for o in terrain.bushes.size():
		if terrain.bushes[o]:
			var key := Vector2i(o % Terrain.N / 64, o / Terrain.N / 64)
			if not spots.has(key):
				spots[key] = PackedInt32Array()
			spots[key].append(o)
	for key: Vector2i in spots:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = spots[key].size()
		for i in mm.instance_count:
			var o: int = spots[key][i]
			var x := (o % Terrain.N) * terrain.cell
			var z := (o / Terrain.N) * terrain.cell
			mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(0.8, 1.35)), Vector3(x, terrain.height(x, z), z)))
			_bush[o] = [mm, i]
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.visibility_range_end = 420
		add_child(node)

## Flatten bushes under a driving tank.
func crush(t: TankSim) -> void:
	for c in t.corners(t.pos, t.yaw):
		var o := terrain.crush(c.x, c.y)
		if o >= 0 and _bush.has(o):
			var x: Transform3D = _bush[o][0].get_instance_transform(_bush[o][1])
			_bush[o][0].set_instance_transform(_bush[o][1], Transform3D(x.basis.scaled(Vector3(1.2, 0.12, 1.2)), x.origin))

## Rocks, rubble and grass tufts. Too small to matter in the fight, so only drawn.
func _scenery() -> void:
	var rocky := terrain.slug in ["quarry", "mountain_pass", "desert_dunes", "coastal_bluffs", "ruined_town"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_blob(st, Vector3(0, 0.12, 0), Vector3(0.5, 0.3, 0.42), Color(0.42, 0.40, 0.36) if terrain.slug != "ruined_town" else Color(0.45, 0.33, 0.27), 3, 6)
	var stone := ShaderMaterial.new()
	stone.shader = load("res://shaders/scenery.gdshader")
	st.set_material(stone)
	_scatter(st.commit(), 9000 if rocky else 2200, func(g: int, x: float, z: float) -> bool: return g in [Defs.ROCK, Defs.SAND, Defs.ROAD, Defs.MUD] or (rocky and g == Defs.GRASS and rng.randf() < 0.3) or terrain.building_at(x + 4, z) >= 0, 0.35, 1.7, 260)
	st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 7:
		var a := k * 2.4
		var at := Vector3(cos(a), 0, sin(a)) * 0.22 * (k % 3)
		var side := Vector3(cos(a + 1.3), 0, sin(a + 1.3)) * 0.05
		for v: Array in [[at - side, 0.5], [at + Vector3(cos(a) * 0.12, 0.42, sin(a) * 0.12), 1.2], [at + side, 0.5]]:
			st.set_color(Color(0.30 * v[1], 0.33 * v[1], 0.14 * v[1]))
			st.set_normal(Vector3.UP)
			st.add_vertex(v[0])
	st.set_material(stone)
	_scatter(st.commit(), 26000, func(g: int, _x: float, _z: float) -> bool: return g == Defs.GRASS, 0.7, 1.5, 130)

func _scatter(mesh: Mesh, tries: int, fits: Callable, small: float, big: float, far: float) -> void:
	var spots := {}
	for k in tries:
		var x := rng.randf_range(6, terrain.size - 6)
		var z := rng.randf_range(6, terrain.size - 6)
		if fits.call(terrain.ground_at(x, z), x, z) and terrain.building_at(x, z) < 0:
			var key := Vector2i(int(x / 100), int(z / 100))
			if not spots.has(key):
				spots[key] = []
			spots[key].append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(small, big)), Vector3(x, terrain.height(x, z), z)))
	for key: Vector2i in spots:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = spots[key].size()
		for i in mm.instance_count:
			mm.set_instance_transform(i, spots[key][i])
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.visibility_range_end = far
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)

func _buildings() -> void:
	if terrain.buildings.is_empty():
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ruined := terrain.slug == "ruined_town"
	for b in terrain.buildings:
		var h: Vector2 = b.half
		var c := Vector3(b.pos.x, 0, b.pos.y)
		var y0: float = b.base - 1.0
		var broken := ruined and rng.randf() < 0.55
		var flat := terrain.slug == "desert_dunes" or terrain.slug == "quarry"
		var total: float = b.top - b.base
		var eaves: float = b.top - (0.0 if broken or flat else minf(total * 0.35, minf(h.x, h.y) * 0.7))
		var tone := Color(1, 1, 1) * rng.randf_range(0.75, 1.1)
		if flat:
			tone *= Color(1.1, 0.98, 0.8)
		tone.a = 1.0
		var ring := [Vector3(-h.x, 0, -h.y), Vector3(h.x, 0, -h.y), Vector3(h.x, 0, h.y), Vector3(-h.x, 0, h.y)]
		for i in 4:
			var p: Vector3 = c + ring[i]
			var q: Vector3 = c + ring[(i + 1) % 4]
			var parts := maxi(1, int(p.distance_to(q) / 2.5)) if broken else 1
			var hp := eaves - (rng.randf() * total * 0.5 if broken else 0.0)
			for k in parts:
				var a := p.lerp(q, float(k) / parts)
				var e := p.lerp(q, float(k + 1) / parts)
				var hq := eaves - (rng.randf() * total * 0.6 if broken else 0.0)
				var u0 := p.distance_to(a)
				var u1 := p.distance_to(e)
				var out := (q - p).cross(Vector3.UP).normalized() * -1.0
				_quad(st, [Vector3(a.x, y0, a.z), Vector3(e.x, y0, e.z), Vector3(e.x, hq, e.z), Vector3(a.x, hp, a.z)],
					[Vector2(u0, 0), Vector2(u1, 0), Vector2(u1, hq - y0 - 1.0), Vector2(u0, hp - y0 - 1.0)], out, tone)
				hp = hq
		var r := Color(tone.r * 0.9, tone.g * 0.9, tone.b * 0.9, 0.0)
		if broken:
			continue
		if flat:
			_quad(st, [c + ring[0] + Vector3.UP * eaves, c + ring[1] + Vector3.UP * eaves, c + ring[2] + Vector3.UP * eaves, c + ring[3] + Vector3.UP * eaves],
				[Vector2.ZERO, Vector2(h.x, 0), h, Vector2(0, h.y)], Vector3.UP, tone)
			continue
		# gable roof along the longer side, with a small overhang
		var along := Vector3(h.x + 0.5, 0, 0) if h.x > h.y else Vector3(0, 0, h.y + 0.5)
		var side := Vector3(0, 0, h.y + 0.5) if h.x > h.y else Vector3(h.x + 0.5, 0, 0)
		var top := c + Vector3.UP * float(b.top)
		var low := c + Vector3.UP * (eaves - 0.25)
		for s: float in [-1.0, 1.0]:
			var n := (side * s).normalized() * 0.6 + Vector3.UP * 0.8
			var run := side.length() * 1.25
			_quad(st, [low - along + side * s, low + along + side * s, top + along, top - along],
				[Vector2(0, run), Vector2(along.length() * 2, run), Vector2(along.length() * 2, 0), Vector2.ZERO], n, r)
			var inset := along * (1.0 - 0.5 / along.length()) * s
			var wall_side := side * (1.0 - 0.5 / side.length())
			for v: Array in [[Vector3.UP * eaves - wall_side, Vector2(0.2, 0.2)], [Vector3.UP * eaves + wall_side, Vector2(0.4, 0.2)], [Vector3.UP * (b.top - 0.1), Vector2(0.3, 0.4)]]:
				st.set_color(tone)
				st.set_normal(along.normalized() * s)
				st.set_uv(v[1])
				st.add_vertex(c + inset + v[0])
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/building.gdshader")
	m.set_shader_parameter("wall", load("res://textures/wall.jpg"))
	m.set_shader_parameter("roof", load("res://textures/roof.jpg"))
	st.set_material(m)
	var node := MeshInstance3D.new()
	node.mesh = st.commit()
	add_child(node)

func _quad(st: SurfaceTool, p: Array, uv: Array, n: Vector3, tone: Color) -> void:
	var order := [0, 1, 2, 0, 2, 3]
	if (p[1] - p[0]).cross(p[2] - p[0]).dot(n) > 0.0:
		order.reverse()                # Godot draws clockwise faces
	for i: int in order:
		st.set_color(tone)
		st.set_normal(n)
		st.set_uv(uv[i])
		st.add_vertex(p[i])
