class_name TankView
extends Node3D
## Draws one tank. The shape is built from the tank's data, so what you see matches what shells hit.

var kind := -1
var team := 0
var spec: Dictionary
var turret_node: Node3D
var gun_node: Node3D
var body: Node3D                   # rocks on the suspension; tracks stay on the ground
var bands: Array[MeshInstance3D] = []
var loose: Array[MeshInstance3D] = []
var wheels: Array[Array] = [[], []]
var paint: ShaderMaterial
var scroll := [0.0, 0.0]
var recoil := 0.0
var rock := Vector2.ZERO           # pitch, roll
var rock_v := Vector2.ZERO
var last_speed := 0.0
var fade := 1.0
var smoke: CPUParticles3D
var fire: CPUParticles3D
var dust: CPUParticles3D
var wrecked := false

const PAINT := [[Color(0.34, 0.35, 0.20), Color(0.22, 0.24, 0.13)], [Color(0.33, 0.34, 0.22), Color(0.24, 0.18, 0.11)], [Color(0.40, 0.37, 0.27), Color(0.25, 0.27, 0.17)], [Color(0.42, 0.37, 0.24), Color(0.29, 0.21, 0.12)]]
const TEAM := [Color(0.82, 0.13, 0.10), Color(0.12, 0.34, 0.85)]

func build(tank_kind: int, tank_team: int) -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	kind = tank_kind
	team = tank_team
	spec = Defs.tank(kind)
	bands.clear()
	loose.clear()
	wheels = [[], []]
	wrecked = false
	paint = ShaderMaterial.new()
	paint.shader = load("res://shaders/tank.gdshader")
	paint.set_shader_parameter("paint", PAINT[kind][0])
	paint.set_shader_parameter("camo", PAINT[kind][1])
	var w: float = spec.hull[0]
	var h: float = spec.hull[1]
	var l: float = spec.hull[2]
	var track := w * 0.17
	body = Node3D.new()
	add_child(body)
	# hull seen from the side: {z, y}, front is -z
	var y0 := 0.45
	var y1 := y0 + h
	var hz := l * 0.5
	var profile := PackedVector2Array([Vector2(-hz * 0.80, y0), Vector2(-hz * 0.97, y0 + h * 0.36), Vector2(-hz * 0.60, y1), Vector2(hz * 0.80, y1), Vector2(hz * 0.95, y0 + h * 0.55), Vector2(hz * 0.80, y0)])
	_add(body, _prism(profile, w - track * 2.0), paint)
	# upper hull over the tracks
	var shelf := y0 + h * 0.60
	var top := PackedVector2Array([Vector2(-hz * 0.74, shelf), Vector2(-hz * 0.60, y1 - 0.02), Vector2(hz * 0.78, y1 - 0.02), Vector2(hz * 0.90, shelf)])
	_add(body, _prism(top, w * 0.98), paint)
	for s: float in [-1.0, 1.0]:
		var x := s * (w * 0.5 - track * 0.5)
		_box(body, Vector3(x, shelf, 0), Vector3(track * 1.06, 0.035, l * 0.97), paint)                # fender
		_box(body, Vector3(x, shelf + 0.13, -hz * 0.80), Vector3(track * 0.5, 0.2, 0.45), paint)       # stowage
		_cylinder(body, Vector3(x * 0.72, y0 + h * 0.58, -hz * 0.86), 0.09, 0.1, _plain(Color(0.75, 0.75, 0.65), 0.2), Vector3(PI / 2, 0, 0))   # lamp
		_cylinder(body, Vector3(s * w * 0.2, y1 - 0.08, hz * 0.95), 0.08, 0.7, _plain(Color(0.14, 0.09, 0.07), 0.9), Vector3(PI / 2, 0, 0))     # exhaust
		_cylinder(body, Vector3(x, shelf + 0.09, hz * 0.45), 0.06, l * 0.3, _plain(Color(0.2, 0.16, 0.1), 0.9), Vector3(PI / 2, 0, 0))
	for i in 5:                        # engine grille
		_box(body, Vector3(0, y1 + 0.012, hz * (0.42 + i * 0.075)), Vector3(w * 0.42, 0.03, 0.07), _plain(Color(0.07, 0.07, 0.06), 0.7))
	_cylinder(body, Vector3(-w * 0.2, y1 + 0.02, -hz * 0.46), 0.26, 0.06, paint)                       # driver's hatch
	_box(body, Vector3(w * 0.2, y1 + 0.05, -hz * 0.55), Vector3(0.32, 0.12, 0.14), paint)
	_tracks(w, l, track)
	_turret()
	smoke = Effects.smoke_loop()
	smoke.position = Vector3(0, y1, hz * 0.55)
	body.add_child(smoke)
	fire = Effects.fire_loop()
	fire.position = Vector3(0, y1, hz * 0.4)
	body.add_child(fire)
	dust = Effects.dust_loop(w)
	dust.position = Vector3(0, 0.2, hz)
	add_child(dust)

func _turret() -> void:
	var tw: float = spec.turret[0]
	var th: float = spec.turret[1]
	var tl: float = spec.turret[2]
	turret_node = Node3D.new()
	turret_node.position = Vector3(0, 0.45 + spec.hull[1] + th * 0.5, spec.turret_z)
	body.add_child(turret_node)
	var fixed: bool = spec.traverse_deg < 90
	var shell_parent := body if fixed else turret_node
	var off := turret_node.position if fixed else Vector3.ZERO
	# plan view, tapering toward the roof
	var a := 0.26 if kind != 2 else 0.18
	var plan := PackedVector2Array([Vector2(-tw * (0.5 - a), -tl * 0.5), Vector2(tw * (0.5 - a), -tl * 0.5), Vector2(tw * 0.5, -tl * 0.18), Vector2(tw * 0.5, tl * 0.25), Vector2(tw * 0.34, tl * 0.5), Vector2(-tw * 0.34, tl * 0.5), Vector2(-tw * 0.5, tl * 0.25), Vector2(-tw * 0.5, -tl * 0.18)])
	_add(shell_parent, _loft(plan, -th * 0.5, th * 0.5, 0.80), paint, off)
	if not fixed:
		_cylinder(body, turret_node.position - Vector3(0, th * 0.5, 0), tw * 0.44, 0.1, paint)
		_box(turret_node, Vector3(0, -0.02, tl * 0.56), Vector3(tw * 0.6, th * 0.55, 0.3), paint)       # rear bin
	_cylinder(shell_parent, off + Vector3(-tw * 0.18, th * 0.5 + 0.09, tl * 0.12), 0.29, 0.2, paint)    # cupola
	_cylinder(shell_parent, off + Vector3(-tw * 0.18, th * 0.5 + 0.2, tl * 0.12), 0.24, 0.04, paint)
	_box(shell_parent, off + Vector3(tw * 0.2, th * 0.5 + 0.13, -tl * 0.1), Vector3(0.3, 0.24, 0.26), paint)   # optics
	_box(shell_parent, off + Vector3(tw * 0.2, th * 0.5 + 0.15, -tl * 0.1 - 0.13), Vector3(0.2, 0.1, 0.02), _plain(Color(0.1, 0.2, 0.25), 0.05))
	_cylinder(shell_parent, off + Vector3(tw * 0.3, th * 0.5 + 0.9, tl * 0.32), 0.012, 1.8, _plain(Color(0.05, 0.05, 0.05), 0.6))      # antenna
	for s: float in [-1.0, 1.0]:       # team markings
		_box(shell_parent, off + Vector3(s * tw * 0.455, 0, tl * 0.04), Vector3(0.05, th * 0.42, 0.42 if team == 0 else 0.3), _plain(TEAM[team], 0.7), Vector3(0, 0, s * 0.1))
	_box(shell_parent, off + Vector3(0, th * 0.5 + 0.012, tl * 0.33), Vector3(tw * 0.42, 0.02, 0.22), _plain(TEAM[team], 0.7))
	gun_node = Node3D.new()
	turret_node.add_child(gun_node)
	var r: float = spec.barrel[1]
	var bl: float = spec.barrel[0]
	_box(gun_node, Vector3(0, 0, -tl * 0.5 - 0.02), Vector3(tw * 0.42, th * 0.6, 0.3), paint)           # mantlet
	_cylinder(gun_node, Vector3(0, 0, -tl * 0.5 - bl * 0.14), r * 1.5, bl * 0.28, paint, Vector3(PI / 2, 0, 0))
	_cylinder(gun_node, Vector3(0, 0, -tl * 0.5 - bl * 0.5), r, bl, paint, Vector3(PI / 2, 0, 0))
	_cylinder(gun_node, Vector3(0, 0, -tl * 0.5 - bl + 0.12), r * 1.65, 0.34 if kind != 0 else 0.16, paint, Vector3(PI / 2, 0, 0))
	_cylinder(gun_node, Vector3(0, 0, -tl * 0.5 - bl - 0.055), r * 0.8, 0.01, _plain(Color(0.01, 0.01, 0.01), 1), Vector3(PI / 2, 0, 0))
	_cylinder(gun_node, Vector3(tw * 0.25, 0, -tl * 0.5 - 0.3), 0.025, 0.4, _plain(Color(0.06, 0.06, 0.06), 0.5), Vector3(PI / 2, 0, 0))

func _tracks(w: float, l: float, track: float) -> void:
	var band_mat := ShaderMaterial.new()
	band_mat.shader = load("res://shaders/track.gdshader")
	var steel := _plain(Color(0.11, 0.10, 0.085), 0.75)
	var count: int = [5, 6, 8, 6][kind]
	var hz := l * 0.5
	var r: float = minf(0.42, l * 0.72 / count * 0.5 + 0.02)
	for side in 2:
		var x := (-1.0 if side == 0 else 1.0) * (w * 0.5 - track * 0.5)
		# belt path in {z, y}
		var path := PackedVector2Array()
		for k in 7:
			var a := PI * 0.5 + PI * k / 6.0
			path.append(Vector2(-hz * 0.84 + cos(a) * hz * 0.16, 0.62 + sin(a) * 0.32))
		path.append(Vector2(-hz * 0.62, 0.03))
		path.append(Vector2(hz * 0.62, 0.03))
		for k in 7:
			var a := -PI * 0.5 + PI * k / 6.0
			path.append(Vector2(hz * 0.84 + cos(a) * hz * 0.16, 0.62 + sin(a) * 0.32))
		for k in range(1, 6):
			path.append(Vector2(lerpf(hz * 0.84, -hz * 0.84, k / 6.0), 0.94 - 0.05 * sin(k * PI / 6.0 * 3.0)))
		var band := _add(self, _belt(path, track * 0.96, true), band_mat, Vector3(x, 0, 0))
		bands.append(band)
		# the same belt lying on the ground behind the wheels, shown when the track is broken
		var flat := PackedVector2Array([Vector2(-hz * 0.4, 0.05), Vector2(hz * 0.8, 0.05), Vector2(hz * 1.25, 0.04), Vector2(hz * 1.9, 0.05)])
		var dead := _add(self, _belt(flat, track * 0.96, false), band_mat, Vector3(x * 1.12, 0, 0))
		dead.visible = false
		loose.append(dead)
		for k in count:
			var z := lerpf(-hz * 0.60, hz * 0.60, float(k) / (count - 1))
			wheels[side].append([_wheel(Vector3(x, 0.06 + r, z), r, track * 0.62, steel), r])
		wheels[side].append([_wheel(Vector3(x, 0.62, -hz * 0.84), 0.30, track * 0.6, steel), 0.30])
		wheels[side].append([_wheel(Vector3(x, 0.62, hz * 0.84), 0.30, track * 0.6, steel), 0.30])

func _wheel(at: Vector3, r: float, width: float, steel: Material) -> Node3D:
	var hub := Node3D.new()
	hub.position = at
	add_child(hub)
	_cylinder(hub, Vector3.ZERO, r, width, _plain(Color(0.045, 0.045, 0.045), 0.95), Vector3(0, 0, PI / 2))
	_cylinder(hub, Vector3.ZERO, r * 0.78, width * 1.06, paint, Vector3(0, 0, PI / 2))
	_cylinder(hub, Vector3.ZERO, r * 0.25, width * 1.25, steel, Vector3(0, 0, PI / 2))
	for k in 6:
		var a := TAU * k / 6.0
		_cylinder(hub, Vector3(0, cos(a), sin(a)) * r * 0.52, r * 0.12, width * 1.1, _plain(Color(0.03, 0.03, 0.03), 0.9), Vector3(0, 0, PI / 2))
	return hub

## Follow a simulated tank.
func follow(s: TankSim, state: Dictionary, dt: float, offset := Vector3.ZERO) -> void:
	position = s.pos + offset
	basis = s.basis
	if not s.alive:
		if not wrecked:
			_wreck()
		return
	if wrecked:
		build(kind, team)
	turret_node.rotation.y = s.turret
	gun_node.rotation.x = s.gun if state.gun_state != Defs.BROKEN else -0.16
	recoil = move_toward(recoil, 0.0, dt * 0.9)
	gun_node.position.z = recoil * 0.5
	var v := s.speed()
	var acc := clampf((v - last_speed) / maxf(dt, 0.001), -8, 8)
	last_speed = lerpf(last_speed, v, minf(1.0, dt * 12))
	var rough := sin(position.x * 1.7 + position.z * 1.3) * 0.004 * minf(absf(v), 8.0)
	var lean := Vector2(acc * 0.006 + rough, clampf((s.vr - s.vl) * v * 0.0025, -0.04, 0.04))
	var left := minf(dt, 0.1)
	while left > 0.0:                  # small steps keep the spring stable at any frame rate
		var h := minf(left, 0.008)
		rock_v += ((lean - rock) * 90.0 - rock_v * 8.0) * h
		rock += rock_v * h
		left -= h
	body.rotation = Vector3(rock.x, 0, rock.y)
	for side in 2:
		var tv := s.vl if side == 0 else s.vr
		scroll[side] = fposmod(scroll[side] + tv * dt, 16.0)
		bands[side].set_instance_shader_parameter("scroll", scroll[side])
		var gone: bool = state["track_l" if side == 0 else "track_r"] == Defs.BROKEN
		bands[side].visible = not gone
		loose[side].visible = gone
		for wheel: Array in wheels[side]:
			wheel[0].rotate_x(-tv * dt / wheel[1])
	smoke.emitting = state.engine != Defs.OK or state.burning
	fire.emitting = state.burning
	dust.emitting = absf(v) > 2.0

func kick() -> void:
	recoil = 1.0
	var a := turret_node.rotation.y
	rock_v += Vector2(cos(a), -sin(a)) * 0.45

func _wreck() -> void:
	wrecked = true
	paint.set_shader_parameter("burnt", 0.92)
	turret_node.rotation += Vector3(0.12, 0.3, -0.16)
	turret_node.position += Vector3(0.25, 0.08, 0.1)
	gun_node.rotation.x = -0.14
	smoke.emitting = true
	smoke.amount = 40
	fire.emitting = true
	dust.emitting = false

func set_fade(f: float) -> void:
	if absf(f - fade) < 0.01:
		return
	fade = f
	for n in find_children("*", "GeometryInstance3D", true, false):
		n.transparency = 1.0 - f

# --- mesh helpers -------------------------------------------------------------

func _plain(c: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m

func _add(parent: Node3D, mesh: Mesh, mat: Material, at := Vector3.ZERO, turn := Vector3.ZERO) -> MeshInstance3D:
	var n := MeshInstance3D.new()
	n.mesh = mesh
	n.material_override = mat
	n.position = at
	n.rotation = turn
	parent.add_child(n)
	return n

func _box(parent: Node3D, at: Vector3, size: Vector3, mat: Material, turn := Vector3.ZERO) -> void:
	var m := BoxMesh.new()
	m.size = size
	_add(parent, m, mat, at, turn)

func _cylinder(parent: Node3D, at: Vector3, r: float, length: float, mat: Material, turn := Vector3.ZERO) -> void:
	var m := CylinderMesh.new()
	m.top_radius = r
	m.bottom_radius = r
	m.height = length
	m.radial_segments = 16
	m.rings = 0
	_add(parent, m, mat, at, turn)

func _face(st: SurfaceTool, p: Array) -> void:
	var n := Vector3.ZERO
	for i in range(1, p.size() - 1):
		n += (p[i + 1] - p[0]).cross(p[i] - p[0])
	n = n.normalized()
	for i in range(1, p.size() - 1):
		for v: Vector3 in [p[0], p[i], p[i + 1]]:
			st.set_normal(n)
			st.set_color(Color.WHITE)
			st.add_vertex(v)

## Side profile {z, y}, listed front-bottom, up, back; extruded across x.
func _prism(profile: PackedVector2Array, width: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := []
	var b := []
	for p in profile:
		a.append(Vector3(-width * 0.5, p.y, p.x))
		b.append(Vector3(width * 0.5, p.y, p.x))
	var n := a.size()
	for i in n:
		var j := (i + 1) % n
		_face(st, [a[j], b[j], b[i], a[i]])
	_face(st, a)
	b.reverse()
	_face(st, b)
	return st.commit()

## Plan outline {x, z} clockwise from above, lofted from y0 to y1 while shrinking.
func _loft(plan: PackedVector2Array, y0: float, y1: float, shrink: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var low := []
	var high := []
	for p in plan:
		low.append(Vector3(p.x, y0, p.y))
		high.append(Vector3(p.x * shrink, y1, p.y * lerpf(shrink, 1.0, 0.4)))
	var n := low.size()
	for i in n:
		var j := (i + 1) % n
		_face(st, [low[j], high[j], high[i], low[i]])
	_face(st, high)
	return st.commit()

func _belt(path: PackedVector2Array, width: float, closed: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := path.size()
	var run := 0.0
	for i in (n if closed else n - 1):
		var a := path[i]
		var b := path[(i + 1) % n]
		var d := a.distance_to(b)
		var dir := (b - a).normalized()
		var out := Vector3(0, -dir.x, dir.y)
		if closed and out.dot(Vector3(0, (a.y + b.y) * 0.5 - 0.5, (a.x + b.x) * 0.5)) < 0.0:
			out = -out
		if not closed:
			out = Vector3.UP
		for v: Array in [[a, -0.5, 0.0], [b, -0.5, d], [b, 0.5, d], [a, -0.5, 0.0], [b, 0.5, d], [a, 0.5, 0.0]]:
			st.set_normal(out)
			st.set_uv(Vector2(v[1] + 0.5, run + v[2]))
			st.add_vertex(Vector3(v[1] * width, v[0].y, v[0].x))
		run += d
	return st.commit()
