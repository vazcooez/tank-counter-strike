extends Node3D
## Builds a model of every shop item and tank and saves its picture for the shop.
## Run: godot --path game res://tests/item_pictures.tscn -- game/textures/items [item ...]

const SIZE := Vector2i(1344, 672)          # three times the saved size, for smooth edges
var view: SubViewport
var cam: Camera3D
var root: Node3D
var steel := metal(Color(0.55, 0.56, 0.58), 0.38)
var dark := metal(Color(0.24, 0.245, 0.255), 0.42)
var iron := metal(Color(0.30, 0.30, 0.30), 0.55)
var brass := metal(Color(0.93, 0.72, 0.36), 0.27)
var copper := metal(Color(0.80, 0.42, 0.25), 0.33)
var olive := paint(Color(0.27, 0.30, 0.15))
var sand := paint(Color(0.62, 0.54, 0.36))
var red := paint(Color(0.68, 0.055, 0.035), 0.28)
var black := paint(Color(0.03, 0.03, 0.03), 0.6)
var rubber := paint(Color(0.045, 0.045, 0.045), 0.9)
var wood := paint(Color(0.42, 0.23, 0.10), 0.6)

func _ready() -> void:
	var out := OS.get_cmdline_user_args()[0]
	var only := OS.get_cmdline_user_args().slice(1)
	view = SubViewport.new()
	view.size = SIZE
	view.transparent_bg = true
	view.own_world_3d = true
	view.msaa_3d = Viewport.MSAA_4X
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(view)
	var env := Environment.new()
	var sky := Sky.new()
	var pm := ProceduralSkyMaterial.new()      # a studio: bright above, dark below, for reflections on metal
	pm.sky_top_color = Color(0.95, 0.96, 1.0)
	pm.sky_horizon_color = Color(0.30, 0.31, 0.34)
	pm.ground_horizon_color = Color(0.22, 0.20, 0.18)
	pm.ground_bottom_color = Color(0.05, 0.05, 0.05)
	sky.sky_material = pm
	sky.process_mode = Sky.PROCESS_MODE_REALTIME
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.ambient_light_energy = 0.7
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.ssao_enabled = true
	env.ssao_radius = 0.25
	var we := WorldEnvironment.new()
	we.environment = env
	view.add_child(we)
	for l: Array in [[Vector3(-48, 40, 0), 1.7, Color(1, 0.95, 0.87), true], [Vector3(-15, -70, 0), 0.55, Color(0.7, 0.82, 1.0), false], [Vector3(-25, 165, 0), 0.9, Color(1, 0.9, 0.75), false]]:
		var s := DirectionalLight3D.new()
		s.rotation_degrees = l[0]
		s.light_energy = l[1]
		s.light_color = l[2]
		s.shadow_enabled = l[3]
		s.directional_shadow_max_distance = 60
		view.add_child(s)
	cam = Camera3D.new()
	cam.fov = 22
	view.add_child(cam)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	for _k in 6:                               # reflections take a few frames
		await RenderingServer.frame_post_draw
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	for id: String in Defs.items().keys() + Defs.TANK_IDS:
		if only and not id in only:
			continue
		root = Node3D.new()
		view.add_child(root)
		var from := Vector3(0.55, 0.42, 1.0)
		if id in Defs.TANK_IDS:
			var v := TankView.new()
			root.add_child(v)
			v.build(Defs.TANK_IDS.find(id), true)
			from = Vector3(-0.95, 0.42, -0.8)
			env.tonemap_exposure = 0.55
		else:
			call(id)
		frame(from)
		await get_tree().process_frame
		view.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var im := view.get_texture().get_image()
		im.resize(SIZE.x / 3, SIZE.y / 3, Image.INTERPOLATE_LANCZOS)
		im.save_png("%s/%s.png" % [out, id])
		root.free()
	get_tree().quit()

## Point the camera so that the whole model just fits.
func frame(from: Vector3) -> void:
	var pts: Array[Vector3] = []
	for m: Node in root.find_children("*", "MeshInstance3D", true, false):
		var b: AABB = m.global_transform * m.get_aabb()
		if m.visible and not (b.size.y > 1.4 and b.size.x < 0.4):      # not the thin antenna
			for k in 8:
				var p := b.get_endpoint(k)
				p.y = minf(p.y, 2.9 if root.get_child(0) is TankView else 99.0)      # the antenna may leave the picture
				pts.append(p)
	var basis := Basis.looking_at(-from.normalized())
	var lo := Vector2.INF
	var hi := -Vector2.INF
	for p in pts:
		var q := Vector2(p.dot(basis.x), p.dot(basis.y))
		lo = lo.min(q)
		hi = hi.max(q)
	var mid := basis.x * (lo.x + hi.x) * 0.5 + basis.y * (lo.y + hi.y) * 0.5
	var tall := maxf(hi.y - lo.y, (hi.x - lo.x) * SIZE.y / SIZE.x) * 1.09
	var deep := 0.0
	for p in pts:
		deep = maxf(deep, (p - mid).dot(basis.z))
	var far := tall * 0.5 / tan(deg_to_rad(cam.fov * 0.5)) + deep * 0.6
	cam.near = 0.02
	cam.far = far * 4.0
	cam.global_transform = Transform3D(basis, mid + basis.z * far)

# --- materials and shapes -----------------------------------------------------------

static func metal(c: Color, rough: float) -> StandardMaterial3D:
	var m := paint(c, rough)
	m.metallic = 0.72
	m.metallic_specular = 0.8
	return m

static func paint(c: Color, rough := 0.55) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	var n := NoiseTexture2D.new()              # slight wear, so that surfaces do not look like plastic
	n.width = 256
	n.height = 256
	n.seamless = true
	n.generate_mipmaps = true
	var f := FastNoiseLite.new()
	f.frequency = 0.03
	f.fractal_octaves = 5
	n.noise = f
	var g := Gradient.new()
	g.set_color(0, Color(0.80, 0.80, 0.80))
	g.set_color(1, Color(1.06, 1.06, 1.06))
	n.color_ramp = g
	m.albedo_texture = n
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE * 1.3
	return m

static func glass(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.04
	m.metallic = 0.3
	m.clearcoat_enabled = true
	m.emission_enabled = true
	m.emission = c * 0.3
	return m

func put(mesh: Mesh, mat: Material, at := Vector3.ZERO, turn := Vector3.ZERO, parent: Node3D = null) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.mesh = mesh
	m.material_override = mat
	m.position = at
	m.rotation_degrees = turn
	(parent if parent else root).add_child(m)
	return m

func group(at := Vector3.ZERO, turn := Vector3.ZERO, parent: Node3D = null) -> Node3D:
	var g := Node3D.new()
	g.position = at
	g.rotation_degrees = turn
	(parent if parent else root).add_child(g)
	return g

## A box with cut edges, which catch the light.
func box(size: Vector3, mat: Material, at := Vector3.ZERO, turn := Vector3.ZERO, parent: Node3D = null, cut := 0.025) -> MeshInstance3D:
	cut = minf(cut, minf(size.x, minf(size.y, size.z)) * 0.3)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := size * 0.5
	var corner := func(sx: float, sy: float, sz: float, axis: int) -> Vector3:
		var v := Vector3(sx, sy, sz) * (h - Vector3.ONE * cut)
		v[axis] = signf([sx, sy, sz][axis]) * h[axis]
		return v
	for axis in 3:                             # faces
		var a := (axis + 1) % 3
		var b := (axis + 2) % 3
		for s: float in [-1.0, 1.0]:
			var q := []
			for e: Array in [[-1, -1], [1, -1], [1, 1], [-1, 1]]:
				var v := Vector3.ZERO
				v[axis] = s
				v[a] = e[0]
				v[b] = e[1]
				q.append(corner.call(v.x, v.y, v.z, axis))
			_quad(st, q)
		for sa: float in [-1.0, 1.0]:            # edges along this axis
			for sb: float in [-1.0, 1.0]:
				var q := []
				for e: Array in [[-1, a], [1, a], [1, b], [-1, b]]:
					var v := Vector3.ZERO
					v[axis] = e[0]
					v[a] = sa
					v[b] = sb
					q.append(corner.call(v.x, v.y, v.z, e[1]))
				_quad(st, q)
	for k in 8:                                # corners
		var v := Vector3(1 if k & 1 else -1, 1 if k & 2 else -1, 1 if k & 4 else -1)
		_quad(st, [corner.call(v.x, v.y, v.z, 0), corner.call(v.x, v.y, v.z, 1), corner.call(v.x, v.y, v.z, 2)])
	return put(st.commit(), mat, at, turn, parent)

## A flat face that points away from the origin.
func _quad(st: SurfaceTool, q: Array) -> void:
	var n: Vector3 = (q[2] - q[0]).cross(q[1] - q[0]).normalized()
	if n.dot(q[0] + q[1] + q[2]) < 0.0:
		q.reverse()
		n = -n
	for i in range(1, q.size() - 1):
		for v: Vector3 in [q[0], q[i], q[i + 1]]:
			st.set_normal(n)
			st.add_vertex(v)

## A triangle whose front is the side its normals point to.
func _tri(st: SurfaceTool, p: Array, n: Array, i: int, j: int, k: int) -> void:
	if (p[k] - p[i]).cross(p[j] - p[i]).dot(n[i] + n[j] + n[k]) < 0.0:
		var t := j
		j = k
		k = t
	for v: int in [i, j, k]:
		st.set_normal(n[v])
		st.add_vertex(p[v])

## Turned on a lathe: pairs of radius and height, from the bottom up.
func lathe(profile: Array, mat: Material, at := Vector3.ZERO, turn := Vector3.ZERO, parent: Node3D = null, sides := 48) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in profile.size() - 1:
		var a := Vector2(profile[i][0], profile[i][1])
		var b := Vector2(profile[i + 1][0], profile[i + 1][1])
		var n2 := Vector2(b.y - a.y, a.x - b.x).normalized()
		for k in sides:
			var d0 := Vector3(cos(TAU * k / sides), 0, sin(TAU * k / sides))
			var d1 := Vector3(cos(TAU * (k + 1) / sides), 0, sin(TAU * (k + 1) / sides))
			var p := []
			var nn := []
			for v: Array in [[d0, a], [d0, b], [d1, b], [d1, a]]:
				p.append(v[0] * v[1].x + Vector3.UP * v[1].y)
				nn.append(v[0] * n2.x + Vector3.UP * n2.y)
			_tri(st, p, nn, 0, 1, 2)
			_tri(st, p, nn, 0, 2, 3)
	return put(st.commit(), mat, at, turn, parent)

func rod(r: float, length: float, mat: Material, at := Vector3.ZERO, turn := Vector3.ZERO, parent: Node3D = null) -> MeshInstance3D:
	var c := minf(r * 0.12, length * 0.2)
	var h := length * 0.5
	return lathe([[0, -h], [r - c, -h], [r, -h + c], [r, h - c], [r - c, h], [0, h]], mat, at, turn, parent)

func bolt(at: Vector3, turn: Vector3, parent: Node3D, r := 0.045) -> void:
	lathe([[r * 1.3, 0], [r * 1.3, r * 0.3], [r, r * 0.3], [r, r * 1.1], [0, r * 1.2]], steel, at, turn, parent, 6)

func hose(points: Array, r: float, mat: Material, parent: Node3D = null) -> void:
	var c := Curve3D.new()
	for i in points.size():
		var t: Vector3 = (points[mini(i + 1, points.size() - 1)] - points[maxi(i - 1, 0)]) / 6.0
		c.add_point(points[i], -t, t)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 60
	for i in n:
		var a := c.sample_baked_with_rotation(c.get_baked_length() * i / n)
		var b := c.sample_baked_with_rotation(c.get_baked_length() * (i + 1) / n)
		for k in 14:
			var e0 := Vector3(cos(TAU * k / 14), sin(TAU * k / 14), 0)
			var e1 := Vector3(cos(TAU * (k + 1) / 14), sin(TAU * (k + 1) / 14), 0)
			var p := []
			var nn := []
			for v: Array in [[a, e0], [b, e0], [b, e1], [a, e1]]:
				p.append(v[0] * (v[1] * r))
				nn.append(v[0].basis * v[1])
			_tri(st, p, nn, 0, 1, 2)
			_tri(st, p, nn, 0, 2, 3)
	put(st.commit(), mat, Vector3.ZERO, Vector3.ZERO, parent)

# --- the items ------------------------------------------------------------------------

func front_plates() -> void:
	for i in 3:
		var g := group(Vector3(i * 0.42 - 0.4, 0, -i * 0.5), Vector3(-24, 14, 0))
		box(Vector3(2.5, 1.35, 0.17), [sand, olive, iron][i], Vector3.ZERO, Vector3.ZERO, g, 0.05)
		for x: float in [-1.08, -0.36, 0.36, 1.08]:
			for y: float in [-0.52, 0.52]:
				bolt(Vector3(x, y, 0.085), Vector3(90, 0, 0), g, 0.065)
		if i == 0:
			for x: float in [-0.7, 0.7]:
				hose([Vector3(x - 0.16, 0.12, 0.08), Vector3(x - 0.13, 0.12, 0.22), Vector3(x + 0.13, 0.12, 0.22), Vector3(x + 0.16, 0.12, 0.08)], 0.035, dark, g)

func side_skirts() -> void:
	rod(0.05, 4.5, dark, Vector3(0, 0.72, -0.06), Vector3(0, 0, 90))
	for i in 4:
		var g := group(Vector3(-1.62 + i * 1.08, 0, 0.02 * (i % 2)), Vector3(0, 0, [0, 1.5, -1, 0][i]))
		box(Vector3(1.04, 1.25, 0.055), sand, Vector3.ZERO, Vector3.ZERO, g, 0.02)
		for x: float in [-0.33, 0.33]:
			box(Vector3(0.13, 0.34, 0.09), dark, Vector3(x, 0.62, 0.02), Vector3.ZERO, g)
			bolt(Vector3(x, 0.55, 0.06), Vector3(90, 0, 0), g, 0.04)
		box(Vector3(0.05, 1.0, 0.05), olive, Vector3(0, -0.02, 0.04), Vector3.ZERO, g)

func strong_tracks() -> void:
	var g := group(Vector3.ZERO, Vector3(0, -22, 0))
	var n := 34
	var straight := 2.3
	var r := 0.62
	var whole := 2 * straight + TAU * r
	for i in n:
		var d := whole * i / n
		var at: Vector2
		var a: float
		if d < straight:
			at = Vector2(-straight / 2 + d, r); a = 0.0
		elif d < straight + PI * r:
			a = (d - straight) / r
			at = Vector2(straight / 2 + sin(a) * r, cos(a) * r)
		elif d < 2 * straight + PI * r:
			a = PI
			at = Vector2(straight / 2 - (d - straight - PI * r), -r)
		else:
			a = PI + (d - 2 * straight - PI * r) / r
			at = Vector2(-straight / 2 + sin(a) * r, cos(a) * r)
		var l := group(Vector3(at.x, at.y, 0), Vector3(0, 0, -rad_to_deg(a)), g)
		box(Vector3(0.205, 0.075, 1.0), iron, Vector3.ZERO, Vector3.ZERO, l, 0.02)
		box(Vector3(0.07, 0.10, 0.94), steel, Vector3(0, 0.065, 0), Vector3.ZERO, l, 0.02)
		box(Vector3(0.09, 0.2, 0.07), dark, Vector3(0, -0.12, 0), Vector3.ZERO, l, 0.02)
		rod(0.035, 1.06, steel, Vector3(0.115, 0, 0), Vector3(90, 0, 0), l)
	for x: float in [-1.15, 0.0, 1.15]:
		for z: float in [-0.27, 0.27]:
			var w := 0.42
			lathe([[0.10, -0.09], [w - 0.09, -0.09], [w, -0.09], [w, 0.09], [w - 0.09, 0.09], [w - 0.11, 0.03], [0.17, 0.03], [0.15, 0.14], [0, 0.15]], olive, Vector3(x, 0, z), Vector3(90, 0, 0), g)
			for k in 6:
				bolt(Vector3(x + cos(k * TAU / 6) * 0.22, sin(k * TAU / 6) * 0.22, z + 0.03), Vector3(90, 0, 0), g, 0.022)

func long_gun() -> void:
	var g := group(Vector3.ZERO, Vector3(0, 0, 0))
	lathe([[0.0, -2.6], [0.17, -2.6], [0.17, -1.2], [0.14, -1.1], [0.125, 1.9], [0.15, 1.92], [0.15, 2.0], [0.21, 2.03], [0.21, 2.2], [0.13, 2.22], [0.13, 2.34], [0.21, 2.36], [0.21, 2.52], [0.13, 2.54], [0.13, 2.62], [0.18, 2.64], [0.18, 2.7], [0.085, 2.7], [0.075, 2.3]], dark, Vector3.ZERO, Vector3(0, 0, -90), g)
	lathe([[0.17, -1.9], [0.27, -1.85], [0.27, -1.3], [0.2, -1.05], [0.17, -1.0]], olive, Vector3.ZERO, Vector3(0, 0, -90), g)
	box(Vector3(0.62, 0.62, 0.62), dark, Vector3(-2.85, 0, 0), Vector3.ZERO, g, 0.06)
	box(Vector3(0.2, 0.44, 0.40), steel, Vector3(-3.1, 0.06, 0), Vector3.ZERO, g, 0.04)
	hose([Vector3(-2.85, 0.1, 0.31), Vector3(-2.85, 0.12, 0.46), Vector3(-2.75, 0.36, 0.5), Vector3(-2.7, 0.55, 0.5)], 0.035, steel, g)
	for z: float in [-0.2, 0.2]:
		rod(0.075, 1.5, iron, Vector3(-1.95, -0.3, z), Vector3(0, 0, 90), g)
	g.rotation_degrees = Vector3(0, 24, 9)
	g.scale = Vector3(0.72, 1.35, 1.35)

func shell(at: Vector3, tip: Array, tip_paint: Material, turn := Vector3.ZERO, parent: Node3D = null) -> void:
	var g := group(at, turn, parent)
	lathe([[0, 0], [0.185, 0], [0.2, 0.012], [0.2, 0.05], [0.17, 0.065], [0.17, 0.09], [0.185, 0.1], [0.172, 1.0], [0.14, 1.12], [0.14, 1.26]], brass, Vector3.ZERO, Vector3.ZERO, g)
	lathe([[0.135, 1.24], [0.142, 1.27], [0.142, 1.31]], copper, Vector3.ZERO, Vector3.ZERO, g)
	lathe(tip, tip_paint, Vector3.ZERO, Vector3.ZERO, g)

func five(tip: Array, tip_paint: Material, extra: Callable) -> void:
	for i in 5:                                # a stack: three below, two on top
		var g := group(Vector3(0.05 * (i % 2), 0.0 if i < 3 else 0.35, (i - 1) * 0.42 if i < 3 else (i - 3.5) * 0.42), Vector3(0, 0, -90))
		shell(Vector3.ZERO, tip, tip_paint, Vector3.ZERO, g)
		extra.call(g)

func ap5() -> void:
	five([[0.136, 1.31], [0.136, 1.48], [0.125, 1.6], [0.1, 1.73], [0.065, 1.85], [0.03, 1.93], [0, 1.97]], metal(Color(0.12, 0.125, 0.135), 0.33), func(g: Node3D) -> void:
		lathe([[0.138, 1.40], [0.138, 1.45]], paint(Color(0.85, 0.85, 0.82), 0.5), Vector3.ZERO, Vector3.ZERO, g))

func he5() -> void:
	five([[0.136, 1.31], [0.137, 1.55], [0.128, 1.66], [0.11, 1.76], [0.085, 1.84], [0.07, 1.87]], paint(Color(0.30, 0.34, 0.12), 0.4), func(g: Node3D) -> void:
		lathe([[0.139, 1.42], [0.139, 1.5]], paint(Color(0.95, 0.72, 0.05), 0.5), Vector3.ZERO, Vector3.ZERO, g)
		lathe([[0.07, 1.86], [0.065, 1.93], [0.045, 1.95], [0.04, 1.99], [0, 2.0]], brass, Vector3.ZERO, Vector3.ZERO, g))

func tungsten5() -> void:
	five([[0.136, 1.31], [0.136, 1.4], [0.09, 1.46], [0.066, 1.5], [0.066, 1.72], [0.052, 1.86], [0.03, 1.99], [0, 2.08]], metal(Color(0.80, 0.83, 0.88), 0.18), func(g: Node3D) -> void:
		lathe([[0.139, 1.33], [0.139, 1.39]], red, Vector3.ZERO, Vector3.ZERO, g))

func loader() -> void:
	var g := group(Vector3.ZERO, Vector3(0, 18, 0))
	box(Vector3(3.0, 0.12, 0.8), olive, Vector3(0, -0.32, 0), Vector3.ZERO, g)
	for z: float in [-0.33, 0.33]:
		box(Vector3(3.0, 0.16, 0.08), steel, Vector3(0, -0.2, z), Vector3.ZERO, g)
	shell(Vector3(-0.35, 0, 0), [[0.136, 1.31], [0.136, 1.48], [0.125, 1.6], [0.1, 1.73], [0.065, 1.85], [0.03, 1.93], [0, 1.97]], dark, Vector3(0, 0, -90), g)
	box(Vector3(0.2, 0.52, 0.5), dark, Vector3(-0.5, 0, 0), Vector3.ZERO, g)
	rod(0.075, 1.0, steel, Vector3(-1.05, 0, 0), Vector3(0, 0, 90), g)
	rod(0.17, 0.8, red, Vector3(-1.5, 0, 0), Vector3(0, 0, 90), g)
	box(Vector3(0.55, 0.62, 0.7), olive, Vector3(-1.75, -0.03, 0), Vector3.ZERO, g, 0.05)
	rod(0.17, 0.12, black, Vector3(-1.75, 0.0, 0.38), Vector3(90, 0, 0), g)
	hose([Vector3(-1.35, 0.15, 0), Vector3(-1.4, 0.5, 0.1), Vector3(-1.9, 0.55, 0.15), Vector3(-1.95, 0.25, 0.1)], 0.04, rubber, g)
	for x: float in [-1.0, 0.4, 1.3]:
		for z: float in [-0.33, 0.33]:
			rod(0.06, 0.12, steel, Vector3(x, -0.08, z), Vector3(90, 0, 0), g)

func tuning() -> void:
	var g := group(Vector3.ZERO, Vector3(0, 24, 0))
	box(Vector3(2.2, 0.7, 0.75), iron, Vector3(0, -0.25, 0), Vector3.ZERO, g, 0.06)
	box(Vector3(2.0, 0.25, 0.5), dark, Vector3(0, -0.7, 0), Vector3.ZERO, g, 0.05)
	for s: float in [-1.0, 1.0]:                # two banks of cylinders in a V
		var b := group(Vector3(0, 0.12, s * 0.2), Vector3(s * 32, 0, 0), g)
		box(Vector3(2.15, 0.6, 0.4), iron, Vector3(0, 0.25, 0), Vector3.ZERO, b, 0.04)
		box(Vector3(2.1, 0.17, 0.44), red, Vector3(0, 0.62, 0), Vector3.ZERO, b, 0.06)
		for k in 6:
			var x := -0.88 + k * 0.35
			bolt(Vector3(x, 0.705, 0), Vector3.ZERO, b, 0.035)
			hose([Vector3(x, 0.35, s * 0.2), Vector3(x, 0.36, s * 0.38), Vector3(x + 0.05, 0.2, s * 0.46), Vector3(x + 0.12, 0.08, s * 0.46)], 0.06, copper, b)
		rod(0.095, 2.3, copper, Vector3(0.1, 0.05, s * 0.47), Vector3(0, 0, 90), b)
	for x: float in [-0.6, 0.0, 0.6]:            # air filters between the banks
		lathe([[0, 0], [0.23, 0], [0.23, 0.05], [0.19, 0.06], [0.19, 0.2], [0.23, 0.21], [0.23, 0.26], [0.05, 0.29], [0, 0.31]], steel, Vector3(x, 0.66, 0), Vector3.ZERO, g)
	rod(0.36, 0.09, steel, Vector3(1.2, -0.15, 0), Vector3(0, 0, 90), g)
	rod(0.15, 0.16, dark, Vector3(1.23, -0.15, 0), Vector3(0, 0, 90), g)
	rod(0.17, 0.09, steel, Vector3(1.2, 0.4, 0.12), Vector3(0, 0, 90), g)
	g.rotation_degrees.y = -32

func optics() -> void:                        # a gun sight: one long tube with a coated lens
	var g := group(Vector3.ZERO, Vector3(0, -40, 0))
	lathe([[0.0, -1.7], [0.2, -1.7], [0.3, -1.62], [0.3, -1.38], [0.19, -1.28], [0.19, -0.75], [0.24, -0.72], [0.24, -0.35], [0.2, -0.32], [0.2, 0.55], [0.36, 0.85], [0.36, 1.32], [0.4, 1.34], [0.4, 1.5], [0.33, 1.5], [0.33, 1.4]], olive, Vector3.ZERO, Vector3(0, 0, -90), g)
	lathe([[0.31, -1.66], [0.33, -1.6], [0.31, -1.4]], rubber, Vector3.ZERO, Vector3(0, 0, -90), g)
	lathe([[0.34, 1.38], [0.27, 1.42], [0.18, 1.445], [0.09, 1.457], [0, 1.46]], glass(Color(0.34, 0.12, 0.52)), Vector3.ZERO, Vector3(0, 0, -90), g)
	rod(0.13, 0.2, steel, Vector3(-0.53, 0.3, 0), Vector3.ZERO, g)
	rod(0.13, 0.2, steel, Vector3(-0.53, 0, 0.3), Vector3(90, 0, 0), g)
	for x: float in [-0.15, 0.4]:
		box(Vector3(0.14, 0.5, 0.5), dark, Vector3(x, -0.04, 0), Vector3.ZERO, g, 0.05)
		bolt(Vector3(x, 0.21, 0.0), Vector3.ZERO, g, 0.05)
	box(Vector3(1.1, 0.1, 0.62), iron, Vector3(0.12, -0.32, 0), Vector3.ZERO, g)

func periscope() -> void:
	var g := group(Vector3.ZERO, Vector3(0, -20, 0))
	lathe([[0.78, -0.5], [0.8, -0.45], [0.8, -0.3], [0.6, -0.26], [0.6, 0.0], [0.56, 0.05], [0.0, 0.05]], olive, Vector3.ZERO, Vector3.ZERO, g)
	for k in 10:
		bolt(Vector3(cos(k * TAU / 10) * 0.7, -0.29, sin(k * TAU / 10) * 0.7), Vector3.ZERO, g, 0.04)
	rod(0.3, 0.9, dark, Vector3(0, 0.4, 0), Vector3.ZERO, g)
	box(Vector3(1.15, 0.62, 0.62), olive, Vector3(0, 1.1, 0), Vector3.ZERO, g, 0.07)
	box(Vector3(1.2, 0.08, 0.78), dark, Vector3(0, 1.45, 0.06), Vector3.ZERO, g)
	for x: float in [-0.27, 0.27]:
		box(Vector3(0.46, 0.42, 0.06), dark, Vector3(x, 1.1, 0.31), Vector3.ZERO, g)
		box(Vector3(0.37, 0.32, 0.03), glass(Color(0.10, 0.42, 0.62)), Vector3(x, 1.1, 0.345), Vector3.ZERO, g, 0.01)
	for s: float in [-1.0, 1.0]:
		rod(0.14, 0.12, steel, Vector3(s * 0.62, 1.1, 0), Vector3(0, 0, 90), g)

func camo() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4
	var n := FastNoiseLite.new()
	n.frequency = 0.45
	var high := func(x: float, z: float) -> float:      # a net draped over something round
		return 0.85 * exp(-(x * x * 0.45 + z * z * 0.9)) + n.get_noise_2d(x * 2.0, z * 2.0) * 0.16
	for k in 17:
		for way in 2:
			var pts := []
			for i in 15:
				var u := -1.0 + 2.0 * i / 14
				var w := -1.0 + 2.0 * k / 16
				var x := (u if way == 0 else w) * 1.75
				var z := (w if way == 0 else u) * 1.15
				pts.append(Vector3(x, high.call(x, z), z))
			hose(pts, 0.012, paint(Color(0.24, 0.22, 0.13), 0.9))
	var tones := [paint(Color(0.20, 0.27, 0.09), 0.9), paint(Color(0.33, 0.36, 0.14), 0.9), paint(Color(0.40, 0.29, 0.14), 0.9), paint(Color(0.13, 0.18, 0.07), 0.9)]
	var sets := []
	for t in 4:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		sets.append(st)
	for k in 1500:                              # strips of cloth
		var x := rng.randf_range(-1.8, 1.8)
		var z := rng.randf_range(-1.2, 1.2)
		if n.get_noise_2d(x * 3 + 50, z * 3) < -0.12:
			continue
		var at := Vector3(x, high.call(x, z) + 0.02, z)
		var turn := Basis.from_euler(Vector3(rng.randf_range(-0.7, 0.7), rng.randf() * TAU, rng.randf_range(-0.7, 0.7)))
		var st: SurfaceTool = sets[clampi(int(n.get_noise_2d(x * 1.6, z * 1.6 + 30) * 5.0 + 2.0), 0, 3)]
		var l := rng.randf_range(0.08, 0.17)
		var w := rng.randf_range(0.025, 0.05)
		var q := [Vector3(-l, 0, 0), Vector3(0, 0.025, -w), Vector3(l, 0, 0), Vector3(0, 0.02, w)]
		for i: int in [0, 1, 2, 0, 2, 3]:
			st.set_normal(turn * Vector3.UP)
			st.add_vertex(at + turn * q[i])
	for t in 4:
		put(sets[t].commit(), tones[t])

func toolkit() -> void:
	var g := group(Vector3.ZERO, Vector3(0, 8, 0))
	box(Vector3(2.3, 0.06, 1.0), red, Vector3(0, -0.45, 0), Vector3.ZERO, g)
	for z: float in [-0.5, 0.5]:
		box(Vector3(2.3, 0.62, 0.05), red, Vector3(0, -0.15, z), Vector3.ZERO, g)
	for x: float in [-1.13, 1.13]:
		box(Vector3(0.05, 0.62, 1.0), red, Vector3(x, -0.15, 0), Vector3.ZERO, g)
	var lid := group(Vector3(0, 0.16, -0.5), Vector3(-18, 0, 0), g)
	box(Vector3(2.3, 0.95, 0.06), red, Vector3(0, 0.47, 0), Vector3.ZERO, lid)
	box(Vector3(2.3, 0.06, 0.2), red, Vector3(0, 0.93, 0.08), Vector3.ZERO, lid)
	for x: float in [-0.7, 0.7]:
		box(Vector3(0.18, 0.22, 0.04), steel, Vector3(x, 0.08, 0.54), Vector3.ZERO, g)
	box(Vector3(2.15, 0.05, 0.86), dark, Vector3(0, 0.02, 0), Vector3.ZERO, g)
	# hammer
	var h := group(Vector3(-0.55, 0.2, 0.12), Vector3(0, 28, 12), g)
	rod(0.055, 1.25, wood, Vector3.ZERO, Vector3(0, 0, 90), h)
	box(Vector3(0.24, 0.2, 0.52), dark, Vector3(-0.62, 0, 0), Vector3.ZERO, h, 0.04)
	# wrenches leaning on the front edge
	for i in 3:
		var w := group(Vector3(0.15 + i * 0.33, 0.3, 0.2), Vector3(-52, 6 - i * 7, 0), g)
		box(Vector3(0.11, 1.0 - i * 0.12, 0.05), steel, Vector3.ZERO, Vector3.ZERO, w)
		for s: float in [-1.0, 1.0]:
			var t := TorusMesh.new()
			t.inner_radius = 0.07
			t.outer_radius = 0.15
			put(t, steel, Vector3(0, s * (0.58 - i * 0.06), 0), Vector3(90, 0, 0), w)
	# screwdriver
	var d := group(Vector3(0.75, 0.25, -0.2), Vector3(0, -35, 20), g)
	rod(0.03, 0.8, steel, Vector3(-0.3, 0, 0), Vector3(0, 0, 90), d)
	rod(0.08, 0.42, paint(Color(0.95, 0.65, 0.05), 0.35), Vector3(0.28, 0, 0), Vector3(0, 0, 90), d)

func smoke() -> void:
	var g := group(Vector3(-0.5, 0, 0), Vector3(0, -25, 0))
	box(Vector3(1.6, 0.14, 0.6), dark, Vector3(0, -0.55, 0), Vector3.ZERO, g)
	for i in 3:
		var t := group(Vector3(-0.52 + i * 0.52, 0, 0), Vector3(38, (1 - i) * -14, 0), g)
		lathe([[0.0, -0.6], [0.2, -0.6], [0.24, -0.55], [0.24, -0.4], [0.205, -0.38], [0.205, 0.55], [0.235, 0.56], [0.235, 0.68], [0.17, 0.68], [0.17, 0.2]], olive, Vector3.ZERO, Vector3.ZERO, t)
		lathe([[0.17, 0.5], [0.1, 0.56], [0, 0.58]], paint(Color(0.55, 0.57, 0.58), 0.4), Vector3.ZERO, Vector3.ZERO, t)
	for i in 2:
		var at := Vector3(0.95 + i * 0.42, -0.62, 0.35 - i * 0.18)
		lathe([[0, 0], [0.17, 0], [0.18, 0.02], [0.18, 0.95], [0.16, 0.98], [0.07, 1.0], [0.07, 1.08], [0.0, 1.1]], paint(Color(0.36, 0.40, 0.42), 0.45), at)
		lathe([[0.183, 0.6], [0.183, 0.72]], paint(Color(0.92, 0.92, 0.88), 0.5), at)
		hose([at + Vector3(0.05, 1.08, 0), at + Vector3(0.17, 1.05, 0.04), at + Vector3(0.21, 0.85, 0.06)], 0.022, steel)
		var ring := TorusMesh.new()
		ring.inner_radius = 0.06
		ring.outer_radius = 0.085
		put(ring, steel, at + Vector3(-0.13, 1.04, 0.05), Vector3(70, 0, 30))

func extinguisher() -> void:
	var g := group(Vector3.ZERO, Vector3(0, 0, -62))        # lying at an angle, to fill a wide picture
	lathe([[0, -1.1], [0.36, -1.1], [0.42, -1.04], [0.42, 0.55], [0.39, 0.7], [0.3, 0.83], [0.17, 0.9], [0.13, 0.92], [0.13, 1.0]], red, Vector3.ZERO, Vector3.ZERO, g)
	lathe([[0.425, -0.35], [0.425, 0.25]], paint(Color(0.92, 0.9, 0.82), 0.5), Vector3.ZERO, Vector3.ZERO, g)
	lathe([[0.43, -0.98], [0.43, -0.9]], black, Vector3.ZERO, Vector3.ZERO, g)
	rod(0.15, 0.28, brass, Vector3(0, 1.1, 0), Vector3.ZERO, g)
	box(Vector3(0.75, 0.07, 0.12), black, Vector3(0.22, 1.38, 0), Vector3(0, 0, 14), g)
	box(Vector3(0.62, 0.06, 0.12), black, Vector3(0.24, 1.2, 0), Vector3(0, 0, -6), g)
	rod(0.12, 0.07, steel, Vector3(0, 1.12, 0.17), Vector3(90, 0, 0), g)
	rod(0.095, 0.02, paint(Color(0.9, 0.92, 0.88), 0.4), Vector3(0, 1.12, 0.21), Vector3(90, 0, 0), g)
	hose([Vector3(-0.12, 1.12, 0), Vector3(-0.45, 1.15, 0.05), Vector3(-0.66, 0.75, 0.1), Vector3(-0.6, 0.1, 0.15), Vector3(-0.55, -0.35, 0.15)], 0.055, rubber, g)
	lathe([[0.06, 0], [0.07, 0.1], [0.16, 0.5], [0.15, 0.5], [0.05, 0.1]], black, Vector3(-0.55, -0.32, 0.15), Vector3(180, 0, 0), g)

func track_links() -> void:
	var g := group(Vector3.ZERO, Vector3(12, -24, 0))
	for i in 6:
		var l := group(Vector3((i - 2.5) * 0.52, sin(i * 1.1) * 0.03, 0), Vector3(0, 0, sin(i * 1.7) * 5), g)
		for z: float in [-0.52, 0.52]:
			box(Vector3(0.42, 0.13, 0.62), iron, Vector3(0, 0, z), Vector3.ZERO, l, 0.03)
			box(Vector3(0.1, 0.12, 0.58), steel, Vector3(0, 0.1, z), Vector3.ZERO, l, 0.03)
		box(Vector3(0.34, 0.11, 0.42), iron, Vector3.ZERO, Vector3.ZERO, l, 0.02)
		for z: float in [-0.12, 0.12]:
			box(Vector3(0.2, 0.36, 0.08), dark, Vector3(0, 0.2, z), Vector3(z * 80, 0, 0), l, 0.03)
		for z: float in [-0.7, -0.36, 0.36, 0.7]:
			rod(0.085, 0.16, dark, Vector3(0.25, 0, z), Vector3(90, 0, 0), l)
		rod(0.042, 1.78, steel, Vector3(0.25, 0, 0), Vector3(90, 0, 0), l)

func sandbags() -> void:
	var g := group(Vector3.ZERO, Vector3(0, -14, 0))
	var rng := RandomNumberGenerator.new()
	rng.seed = 2
	for row in 3:
		for deep in 2:
			for k in 3 - row:
				var tone := rng.randf_range(0.85, 1.12)
				var cloth := paint(Color(0.55, 0.45, 0.29) * tone, 0.95)
				cloth.uv1_scale = Vector3.ONE * 3.0
				var b := group(Vector3((k - (2 - row) * 0.5) * 1.12 + rng.randf_range(-0.04, 0.04), row * 0.36, deep * -0.62 + rng.randf_range(-0.04, 0.04)), Vector3(0, rng.randf_range(-6, 6), rng.randf_range(-4, 4)), g)
				var pts := []
				for i in 17:                      # a full sack, a little flat at the ends
					var x := -1.0 + i / 8.0
					pts.append([pow(1.0 - pow(absf(x), 3.2), 0.5) * 0.36 + (0.0 if absf(x) == 1.0 else 0.03), x * 0.55])
				var sack := lathe(pts, cloth, Vector3.ZERO, Vector3(0, 0, -90), b, 28)
				sack.scale = Vector3(0.62, 1, 1)
				rod(0.055, 0.1, cloth, Vector3(0.6, 0.01, 0), Vector3(0, 0, 90), b)
				lathe([[0.062, -0.02], [0.075, 0], [0.062, 0.02]], wood, Vector3(0.575, 0.01, 0), Vector3(0, 0, -90), b)
				lathe([[0.05, 0], [0.16, 0.13], [0.15, 0.14], [0.04, 0.02]], cloth, Vector3(0.62, 0.01, 0), Vector3(0, 0, -90), b, 12)

func gear(r: float, thick: float, teeth: int, mat: Material, at: Vector3, parent: Node3D, hole := 0.0) -> void:
	lathe([[hole, -thick / 2], [r, -thick / 2], [r, thick / 2], [hole, thick / 2], [hole, -thick / 2]], mat, at, Vector3.ZERO, parent)
	for k in teeth:
		var a := TAU * k / teeth
		box(Vector3(TAU * r / teeth * 0.95, thick, TAU * r / teeth * 0.5), mat, at + Vector3(cos(a), 0, sin(a)) * r * (1.0 + 1.2 / teeth), Vector3(0, 90 - rad_to_deg(a) + 90, 0), parent, 0.01)

func power_traverse() -> void:
	var g := group(Vector3.ZERO, Vector3(8, 0, 0))
	gear(1.25, 0.2, 48, steel, Vector3(-0.55, 0, 0), g, 0.98)
	lathe([[0.98, -0.2], [1.12, -0.2], [1.12, -0.1], [0.98, -0.1]], dark, Vector3(-0.55, 0, 0), Vector3.ZERO, g)
	for k in 14:
		bolt(Vector3(-0.55 + cos(k * TAU / 14) * 1.11, 0.1, sin(k * TAU / 14) * 1.11), Vector3.ZERO, g, 0.035)
	gear(0.3, 0.26, 13, brass, Vector3(1.07, 0.02, 0), g, 0.05)
	lathe([[0, 0], [0.34, 0], [0.36, 0.03], [0.36, 0.16], [0.3, 0.2], [0.3, 0.86], [0.27, 0.92], [0.14, 0.95], [0.14, 1.05], [0, 1.06]], olive, Vector3(1.07, 0.18, 0), Vector3.ZERO, g)
	for k in 8:
		bolt(Vector3(1.07 + cos(k * TAU / 8) * 0.33, 0.35, sin(k * TAU / 8) * 0.33), Vector3.ZERO, g, 0.025)
	hose([Vector3(1.3, 0.85, 0.1), Vector3(1.65, 0.9, 0.2), Vector3(1.8, 0.45, 0.3), Vector3(2.0, 0.0, 0.3)], 0.05, rubber, g)
	hose([Vector3(1.3, 0.65, 0.16), Vector3(1.5, 0.66, 0.3), Vector3(1.62, 0.3, 0.42), Vector3(1.8, -0.08, 0.45)], 0.05, rubber, g)

func wide_tracks() -> void:
	var g := group(Vector3.ZERO, Vector3(0, 62, 0))
	for i in 4:
		var l := group(Vector3((i - 1.5) * 0.56, 0, 0), Vector3.ZERO, g)
		box(Vector3(0.5, 0.12, 1.5), iron, Vector3.ZERO, Vector3.ZERO, l, 0.03)
		for z: float in [-1.0, 1.0]:              # the added width, bolted on outside
			box(Vector3(0.5, 0.09, 0.8), sand, Vector3(0, 0, z * 1.13), Vector3(z * 3, 0, 0), l, 0.03)
			box(Vector3(0.1, 0.16, 0.74), sand, Vector3(0, 0.1, z * 1.13), Vector3(z * 3, 0, 0), l, 0.03)
			for x: float in [-0.15, 0.15]:
				bolt(Vector3(x, 0.05, z * 0.84), Vector3.ZERO, l, 0.04)
		box(Vector3(0.1, 0.17, 1.4), steel, Vector3(0, 0.1, 0), Vector3.ZERO, l, 0.03)
		for z: float in [-0.2, 0.2]:
			box(Vector3(0.24, 0.34, 0.1), dark, Vector3(0, 0.24, z), Vector3.ZERO, l, 0.03)
		rod(0.05, 1.66, steel, Vector3(0.28, 0, 0), Vector3(90, 0, 0), l)

func ready_rack() -> void:
	var g := group(Vector3.ZERO, Vector3(0, -20, 0))
	box(Vector3(2.9, 0.1, 0.72), olive, Vector3(0, -0.05, 0), Vector3.ZERO, g)
	box(Vector3(2.9, 1.5, 0.07), olive, Vector3(0, 0.7, -0.36), Vector3.ZERO, g)
	for x: float in [-1.42, 1.42]:
		box(Vector3(0.07, 1.5, 0.72), olive, Vector3(x, 0.7, 0), Vector3.ZERO, g)
	var ap := [[0.136, 1.31], [0.136, 1.48], [0.125, 1.6], [0.1, 1.73], [0.065, 1.85], [0.03, 1.93], [0, 1.97]]
	var he := [[0.136, 1.31], [0.137, 1.55], [0.128, 1.66], [0.11, 1.76], [0.085, 1.84], [0.07, 1.87], [0.05, 1.98], [0, 2.0]]
	for i in 6:
		shell(Vector3(-1.15 + i * 0.46, 0, 0), he if i % 2 else ap, paint(Color(0.30, 0.34, 0.12), 0.4) if i % 2 else metal(Color(0.12, 0.125, 0.135), 0.33), Vector3.ZERO, g)
		if i % 2:
			lathe([[0.139, 1.42], [0.139, 1.5]], paint(Color(0.95, 0.72, 0.05), 0.5), Vector3(-1.15 + i * 0.46, 0, 0), Vector3.ZERO, g)
	for y: float in [0.38, 0.98]:
		box(Vector3(2.9, 0.11, 0.05), dark, Vector3(0, y, 0.25), Vector3.ZERO, g)
		for i in 6:
			box(Vector3(0.12, 0.15, 0.06), steel, Vector3(-1.15 + i * 0.46, y, 0.29), Vector3.ZERO, g)

func wet_stowage() -> void:
	var g := group(Vector3.ZERO, Vector3(0, 16, 0))
	var water := glass(Color(0.06, 0.34, 0.50))
	for z: float in [-0.62, 0.62]:
		box(Vector3(2.7, 0.95, 0.06), sand, Vector3(0, 0, z), Vector3.ZERO, g)
	for x: float in [-1.33, 1.33]:
		box(Vector3(0.06, 0.95, 1.24), sand, Vector3(x, 0, 0), Vector3.ZERO, g)
	for z: float in [-0.5, 0.5]:                   # water jackets on both sides of the shells
		box(Vector3(2.55, 0.86, 0.16), water, Vector3(0, 0.02, z), Vector3.ZERO, g)
	box(Vector3(2.6, 0.06, 1.2), dark, Vector3(0, -0.2, 0), Vector3.ZERO, g)
	for i in 5:
		for z: float in [-0.19, 0.19]:
			rod(0.17, 0.5, brass, Vector3(-1.02 + i * 0.51, 0.22, z), Vector3.ZERO, g)
			lathe([[0.17, 0], [0.155, 0.03], [0.08, 0.03], [0.07, 0.01], [0, 0.01]], brass, Vector3(-1.02 + i * 0.51, 0.47, z), Vector3.ZERO, g)
	var lid := group(Vector3(0, 0.48, -0.65), Vector3(-22, 0, 0), g)
	box(Vector3(2.7, 1.15, 0.07), sand, Vector3(0, 0.57, 0), Vector3.ZERO, lid)
	box(Vector3(2.2, 0.08, 0.05), dark, Vector3(0, 0.3, 0.05), Vector3.ZERO, lid)
	box(Vector3(2.2, 0.08, 0.05), dark, Vector3(0, 0.85, 0.05), Vector3.ZERO, lid)
	for x: float in [-0.75, 0.75]:
		box(Vector3(0.2, 0.26, 0.06), steel, Vector3(x, 0.32, 0.66), Vector3.ZERO, g)
	rod(0.1, 0.12, red, Vector3(1.1, 0.5, 0.5), Vector3.ZERO, g)

func flash_hider() -> void:
	var g := group(Vector3.ZERO, Vector3(0, -34, 0))
	rod(0.24, 1.7, dark, Vector3(-1.3, 0, 0), Vector3(0, 0, 90), g)
	lathe([[0.25, -0.55], [0.34, -0.52], [0.34, -0.3], [0.28, -0.27], [0.28, -0.1], [0.36, 0.05], [0.6, 1.25], [0.62, 1.32], [0.56, 1.32], [0.53, 1.2], [0.2, 0.0]], iron, Vector3.ZERO, Vector3(0, 0, -90), g)
	for k in 8:
		bolt(Vector3(-0.41, cos(k * TAU / 8) * 0.33, sin(k * TAU / 8) * 0.33), Vector3(k * 45, 0, 0), g, 0.035)
	for k in 9:                                 # slots that let the gas out sideways
		var a := TAU * k / 9
		box(Vector3(0.62, 0.02, 0.1), black, Vector3(0.68, cos(a) * 0.487, sin(a) * 0.487), Vector3(rad_to_deg(a), 0, 11.4), group(Vector3.ZERO, Vector3.ZERO, g), 0.004)

func binoculars() -> void:
	var g := group(Vector3.ZERO, Vector3(-62, 22, 0))        # lying flat, the big lenses toward us
	for s: float in [-1.0, 1.0]:
		var b := group(Vector3(s * 0.5, 0, 0), Vector3(0, 0, s * -4), g)
		lathe([[0.0, -1.02], [0.16, -1.02], [0.24, -0.98], [0.25, -0.8], [0.17, -0.72], [0.17, -0.45]], black, Vector3(s * -0.13, 0, 0), Vector3.ZERO, b)
		box(Vector3(0.68, 0.62, 0.46), black, Vector3(0.02 * s, -0.18, 0), Vector3.ZERO, b, 0.09)
		lathe([[0.3, 0.08], [0.31, 0.2], [0.40, 0.85], [0.44, 0.88], [0.44, 1.05], [0.38, 1.05], [0.37, 0.96]], black, Vector3(s * 0.08, 0, 0), Vector3.ZERO, b)
		lathe([[0.445, 0.9], [0.45, 0.96], [0.445, 1.02]], brass, Vector3(s * 0.08, 0, 0), Vector3.ZERO, b)
		lathe([[0.38, 0.95], [0.3, 0.99], [0.18, 1.02], [0, 1.03]], glass(Color(0.42, 0.24, 0.08)), Vector3(s * 0.08, 0, 0), Vector3.ZERO, b)
	rod(0.1, 1.0, brass, Vector3(0, 0.0, 0), Vector3.ZERO, g)
	rod(0.17, 0.16, steel, Vector3(0, -0.45, 0), Vector3.ZERO, g)
	for y: float in [-0.3, 0.3]:
		box(Vector3(0.62, 0.1, 0.12), black, Vector3(0, y, 0), Vector3.ZERO, g)
	hose([Vector3(-0.9, -0.3, 0), Vector3(-1.35, -0.7, 0.05), Vector3(-1.5, 0.1, 0.0), Vector3(-1.3, 0.75, -0.05), Vector3(-1.75, 1.0, -0.05)], 0.04, paint(Color(0.30, 0.15, 0.07), 0.7), g)
	hose([Vector3(0.9, -0.3, 0), Vector3(1.35, -0.75, 0.05), Vector3(1.65, -0.2, 0.0), Vector3(1.4, 0.5, -0.05), Vector3(1.8, 0.85, -0.05)], 0.04, paint(Color(0.30, 0.15, 0.07), 0.7), g)

func fuel_seal() -> void:
	var g := group(Vector3.ZERO, Vector3(0, 28, 0))
	# the layers show at the cut end: steel, soft rubber, cord, steel
	for l: Array in [[0.62, 1.0, sand], [0.575, 1.14, rubber], [0.53, 1.28, paint(Color(0.62, 0.30, 0.10), 0.85)], [0.485, 1.42, steel]]:
		var r: float = l[0]
		lathe([[0, -1.45 + (0.62 - r)], [r - 0.12, -1.45 + (0.62 - r)], [r, -1.33 + (0.62 - r)], [r, l[1]], [r - 0.045, l[1]], [r - 0.045, l[1] - 0.3]], l[2], Vector3.ZERO, Vector3(0, 0, -90), g)
	lathe([[0, 1.3], [0.45, 1.3]], paint(Color(0.45, 0.20, 0.03), 0.08), Vector3.ZERO, Vector3(0, 0, -90), g)
	for x: float in [-0.95, 0.35]:
		lathe([[0.625, -0.07], [0.66, -0.07], [0.66, 0.07], [0.625, 0.07]], dark, Vector3(x, 0, 0), Vector3(0, 0, -90), g)
		box(Vector3(0.16, 0.16, 0.2), steel, Vector3(x, 0.45, 0.5), Vector3(45, 0, 0), g)
	lathe([[0.2, 0], [0.2, 0.1], [0.26, 0.11], [0.26, 0.25], [0.2, 0.28], [0, 0.28]], red, Vector3(-0.3, 0.58, 0), Vector3.ZERO, g, 12)
	for x: float in [-0.95, 0.35]:
		box(Vector3(0.22, 0.25, 1.1), dark, Vector3(x, -0.62, 0), Vector3.ZERO, g)

func first_aid() -> void:
	var g := group(Vector3.ZERO, Vector3(0, 10, 0))
	var case_ := paint(Color(0.05, 0.27, 0.11), 0.45)
	var white := paint(Color(0.93, 0.93, 0.90), 0.6)
	box(Vector3(1.9, 1.25, 0.62), case_, Vector3(-0.5, 0, 0), Vector3(-10, 0, 0), g, 0.09)
	var f := group(Vector3(-0.5, 0, 0), Vector3(-10, 0, 0), g)
	box(Vector3(0.24, 0.78, 0.03), white, Vector3(0, 0, 0.32), Vector3.ZERO, f, 0.008)
	box(Vector3(0.78, 0.24, 0.032), white, Vector3(0, 0, 0.32), Vector3.ZERO, f, 0.008)
	box(Vector3(1.92, 0.03, 0.64), dark, Vector3(0, 0.36, 0), Vector3.ZERO, f)
	for x: float in [-0.6, 0.6]:
		box(Vector3(0.16, 0.24, 0.06), steel, Vector3(x, 0.36, 0.33), Vector3.ZERO, f)
	hose([Vector3(-0.35, 0.62, 0), Vector3(-0.32, 0.85, 0), Vector3(0.32, 0.85, 0), Vector3(0.35, 0.62, 0)], 0.045, dark, f)
	for r: Array in [[Vector3(0.95, -0.42, 0.35), 0.27, 0.42], [Vector3(1.45, -0.46, 0.15), 0.22, 0.34]]:      # rolls of bandage
		lathe([[0, -r[2] / 2], [0.07, -r[2] / 2], [r[1], -r[2] / 2], [r[1], r[2] / 2], [0.07, r[2] / 2], [0.07, 0], [0, 0]], white, r[0] + Vector3(0, r[1] * 0.5 - 0.1, 0), Vector3.ZERO, g)
		for k in 4:
			lathe([[r[1] * (0.35 + k * 0.18), 0], [r[1] * (0.35 + k * 0.18) + 0.012, 0.004]], paint(Color(0.6, 0.6, 0.56), 0.9), r[0] + Vector3(0, r[1] * 0.5 - 0.1 + r[2] / 2, 0), Vector3.ZERO, g)
	lathe([[0, 0], [0.13, 0], [0.13, 0.4], [0.07, 0.47], [0.07, 0.52]], glass(Color(0.30, 0.12, 0.03)), Vector3(1.05, -0.62, -0.25), Vector3.ZERO, g)
	rod(0.09, 0.12, black, Vector3(1.05, -0.06, -0.25), Vector3.ZERO, g)
