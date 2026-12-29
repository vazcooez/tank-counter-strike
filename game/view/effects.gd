class_name Effects
extends Node3D
## Smoke, fire, flashes, shell tracers and sounds.

static var _puff: Texture2D
var focus := Vector3.INF           # the player, for shells passing close
static var _curve: Curve
var tracers: Dictionary = {}       # shell id -> {node, pos, vel}
var grenades: Dictionary = {}      # id -> [Grenade, node]
var craters: Array[Decal] = []
var sounds: Dictionary = {}
var listener := Vector3.ZERO
var marks: MultiMesh
var next_mark := 0
const MOST_BURSTS := 60
const MOST_LIGHTS := 10
const MOST_SOUNDS := 32
var bursts := 0
var lights := 0
var voices := 0
var flying: Array = []             # machine-gun tracers: [node, velocity, life]

static func puff() -> Texture2D:
	if _puff == null:
		var size := 64
		var im := Image.create(size, size, false, Image.FORMAT_RGBA8)
		var n := FastNoiseLite.new()
		n.frequency = 0.06
		for y in size:
			for x in size:
				var d := Vector2(x - 31.5, y - 31.5).length() / 32.0
				var a := clampf(1.0 - d, 0, 1)
				im.set_pixel(x, y, Color(1, 1, 1, clampf(a * a * (1.5 + n.get_noise_2d(x, y) * 1.6), 0, 1)))
		_puff = ImageTexture.create_from_image(im)
		_curve = Curve.new()
		_curve.add_point(Vector2(0, 0.55))
		_curve.add_point(Vector2(1, 1))
	return _puff

static var _quads: Dictionary = {}     # shared by all particles of one size and kind
static var _fades: Dictionary = {}

static func _quad(size: float, glow: bool) -> QuadMesh:
	var key := [snappedf(size, 0.01), glow]
	if _quads.has(key):
		return _quads[key]
	var q := QuadMesh.new()
	q.size = Vector2.ONE * size
	var m := StandardMaterial3D.new()
	m.albedo_texture = puff()
	m.vertex_color_use_as_albedo = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true      # without it, particles that are not out yet show as black squares
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED if glow else BaseMaterial3D.SHADING_MODE_PER_VERTEX
	m.proximity_fade_enabled = true
	m.proximity_fade_distance = 0.6
	if glow:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	q.material = m
	_quads[key] = q
	return q

static func _particles(amount: int, life: float, size: float, from: Color, to: Color, glow := false) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.mesh = _quad(size, glow)
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.amount = amount
	p.lifetime = life
	p.scale_amount_curve = _curve
	p.angle_min = -180
	p.angle_max = 180
	if not _fades.has([from, to]):
		var g := Gradient.new()
		g.set_color(0, from)
		g.set_color(1, to)
		_fades[[from, to]] = g
	p.color_ramp = _fades[[from, to]]
	p.gravity = Vector3.ZERO
	p.local_coords = false
	return p

static func smoke_loop() -> CPUParticles3D:
	var p := _particles(22, 3.0, 2.6, Color(0.07, 0.065, 0.06, 0.75), Color(0.25, 0.25, 0.25, 0))
	p.direction = Vector3(0.25, 1, 0.1)
	p.spread = 12
	p.initial_velocity_min = 1.8
	p.initial_velocity_max = 3.2
	p.emitting = false
	return p

static func fire_loop() -> CPUParticles3D:
	var p := _particles(26, 0.7, 1.3, Color(1.0, 0.55, 0.15, 0.9), Color(0.7, 0.1, 0.0, 0), true)
	p.direction = Vector3.UP
	p.spread = 15
	p.initial_velocity_min = 1.5
	p.initial_velocity_max = 3.0
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.6
	p.emitting = false
	return p

static func dust_loop(width: float) -> CPUParticles3D:
	var p := _particles(16, 1.6, 2.4, Color(0.45, 0.39, 0.30, 0.28), Color(0.5, 0.45, 0.36, 0))
	p.direction = Vector3(0, 0.6, 1)
	p.spread = 30
	p.initial_velocity_min = 0.4
	p.initial_velocity_max = 1.4
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(width * 0.5, 0.05, 0.4)
	p.emitting = false
	return p

func burst(at: Vector3, dir: Vector3, amount: int, life: float, size: float, speed: float, spread: float, from: Color, to: Color, glow := false, fall := 0.0) -> void:
	# in a big battle, skip what is too far away or too much to notice
	if bursts >= MOST_BURSTS or at.distance_to(listener) > 700.0 or (bursts > MOST_BURSTS / 2 and at.distance_to(listener) > 200.0):
		return
	bursts += 1
	var p := _particles(amount, life, size, from, to, glow)
	p.one_shot = true
	p.explosiveness = 0.95
	p.direction = dir
	p.spread = spread
	p.initial_velocity_min = speed * 0.3
	p.initial_velocity_max = speed
	p.damping_min = speed * 0.5 if fall == 0.0 else 0.0
	p.damping_max = p.damping_min
	p.gravity = Vector3.DOWN * fall
	add_child(p)
	p.global_position = at
	p.emitting = true
	get_tree().create_timer(life + 0.4).timeout.connect(func() -> void:
		bursts -= 1
		p.queue_free())

func flash(at: Vector3, energy: float, reach: float) -> void:
	if lights >= MOST_LIGHTS or at.distance_to(listener) > 400.0:
		return
	lights += 1
	var o := OmniLight3D.new()
	o.light_color = Color(1, 0.75, 0.4)
	o.light_energy = energy
	o.omni_range = reach
	add_child(o)
	o.global_position = at
	var t := create_tween()
	t.tween_property(o, "light_energy", 0.0, 0.16)
	t.tween_callback(func() -> void:
		lights -= 1
		o.queue_free())

func muzzle(at: Vector3, dir: Vector3) -> void:
	flash(at, 7, 16)
	burst(at, dir, 14, 0.13, 1.6, 12, 14, Color(1, 0.8, 0.4, 1), Color(1, 0.3, 0.05, 0), true)
	burst(at, dir, 18, 1.5, 2.0, 9, 28, Color(0.42, 0.41, 0.39, 0.45), Color(0.45, 0.44, 0.42, 0))
	burst(at + Vector3.DOWN * 1.4, Vector3.UP, 14, 1.3, 2.6, 5, 85, Color(0.36, 0.31, 0.24, 0.3), Color(0.38, 0.34, 0.27, 0))
	play("shot", at, 6)

static var _streaks: Dictionary = {}
static func _streak(size: Vector3) -> BoxMesh:
	if not _streaks.has(size):
		_streaks[size] = BoxMesh.new()
		_streaks[size].size = size
	return _streaks[size]

func shell(id: int, at: Vector3, vel: Vector3) -> void:
	var m := MeshInstance3D.new()
	m.mesh = _streak(Vector3(0.09, 0.09, 7.0))
	m.material_override = tracer_paint()
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(m)
	tracers[id] = {"node": m, "pos": at, "vel": vel, "life": 6.0, "from": at}

func impact(d: Dictionary) -> void:
	var at: Vector3 = d.pos
	var n: Vector3 = d.normal
	if tracers.has(d.id):
		if d.done:
			tracers[d.id].node.queue_free()
			tracers.erase(d.id)
		else:
			tracers[d.id].pos = at
			tracers[d.id].vel = d.vel
	if grenades.has(d.id):
		grenades[d.id][1].queue_free()
		grenades.erase(d.id)
	if d.he:
		explosion(at, 0.4 if d.get("grenade", false) else 0.8)
		return
	match d.result:
		Defs.HIT_GROUND:
			burst(at, n, 22, 1.4, 1.8, 9, 32, Color(0.36, 0.30, 0.22, 0.8), Color(0.45, 0.39, 0.3, 0))
			burst(at, n, 16, 0.9, 0.22, 11, 40, Color(0.2, 0.16, 0.11, 1), Color(0.2, 0.16, 0.11, 1), false, 14)
			crater(at, 2.2)
			play("thud", at, 0)
		Defs.HIT_RICOCHET:
			burst(at, d.get("vel", n), 34, 0.45, 0.16, 26, 26, Color(1, 0.85, 0.5, 1), Color(1, 0.4, 0.1, 0), true, 12)
			play("ricochet", at, 4)
		Defs.HIT_PIERCED:
			flash(at, 5, 9)
			burst(at, n, 30, 0.4, 0.2, 20, 60, Color(1, 0.8, 0.45, 1), Color(1, 0.3, 0.05, 0), true, 12)
			burst(at, n, 14, 1.6, 1.6, 4, 40, Color(0.12, 0.11, 0.1, 0.8), Color(0.3, 0.3, 0.3, 0))
			play("pierce", at, 5)
		_:
			burst(at, n, 24, 0.35, 0.16, 18, 60, Color(1, 0.8, 0.5, 1), Color(1, 0.4, 0.1, 0), true, 12)
			burst(at, n, 8, 0.8, 1.0, 3, 40, Color(0.4, 0.38, 0.35, 0.5), Color(0.4, 0.4, 0.4, 0))
			play("clang", at, 3)

func explosion(at: Vector3, power: float) -> void:
	flash(at + Vector3.UP, 12 * power, 28 * power)
	burst(at, Vector3.UP, 26, 0.55, 3.2 * power, 13 * power, 75, Color(1, 0.62, 0.22, 1), Color(0.8, 0.12, 0, 0), true)
	burst(at, Vector3.UP, 30, 3.4, 4.4 * power, 9 * power, 65, Color(0.09, 0.08, 0.07, 0.85), Color(0.3, 0.29, 0.28, 0))
	burst(at, Vector3.UP, 34, 1.5, 0.26, 18 * power, 60, Color(0.1, 0.08, 0.06, 1), Color(0.1, 0.08, 0.06, 1), false, 14)
	crater(at, 3.5 * power)
	play("boom", at, 8 * power)

func crater(at: Vector3, size: float) -> void:
	var d := Decal.new()
	d.texture_albedo = puff()
	d.modulate = Color(0.07, 0.055, 0.04, 0.9)
	d.size = Vector3(size * 2, 4, size * 2)
	d.distance_fade_enabled = true
	d.distance_fade_begin = 180
	add_child(d)
	d.global_position = at
	craters.append(d)
	if craters.size() > 60:
		craters.pop_front().queue_free()

## Smoke grenade: hides what is behind it for as long as the server says.
func smoke_cloud(at: Vector3) -> void:
	var p := _particles(90, 5.0, 12.0, Color(0.60, 0.61, 0.60, 0.6), Color(0.68, 0.69, 0.68, 0))
	p.mesh = p.mesh.duplicate()
	p.mesh.material = p.mesh.material.duplicate()
	p.mesh.material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED      # lit smoke turns black against the sun
	p.mesh.material.proximity_fade_distance = 3.0
	p.direction = Vector3.UP
	p.spread = 80
	p.initial_velocity_min = 0.3
	p.initial_velocity_max = 1.4
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = Defs.SMOKE_R * 0.6
	p.explosiveness = 0.6
	add_child(p)
	p.global_position = at + Vector3.UP * 2.0
	p.emitting = true
	play("thud", at, 0)
	get_tree().create_timer(Defs.SMOKE_S - 3.0).timeout.connect(func() -> void: p.emitting = false)
	get_tree().create_timer(Defs.SMOKE_S + 3.0).timeout.connect(p.queue_free)

func mg(at: Vector3, dir: Vector3, far: float) -> void:
	var m := MeshInstance3D.new()
	m.mesh = _streak(Vector3(0.035, 0.035, 3.0))
	m.material_override = tracer_paint()
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(m)
	dir = (dir + Vector3(randfn(0, 0.004), randfn(0, 0.004), randfn(0, 0.004))).normalized()
	m.look_at_from_position(at, at + dir, Vector3.UP)
	flying.append([m, dir * 500.0, minf(far, Defs.MG_RANGE) / 500.0])
	flash(at, 1.5, 5)
	play("mg", at, 0)
	if far < Defs.MG_RANGE:
		burst(at + dir * (far - 0.3), Vector3.UP, 5, 0.6, 0.55, 3, 30, Color(0.5, 0.44, 0.34, 0.6), Color(0.5, 0.45, 0.36, 0))

## on: 0 nothing, 1 ground or a wall, 2 a tank, 3 a person
## muzzle: where the player's own pistol is on the screen; its flash and sound were made at once.
func pistol(at: Vector3, dir: Vector3, far: float, on: int, muzzle_at := Vector3.INF) -> void:
	var own := muzzle_at != Vector3.INF
	var end := at + dir * far
	var from := muzzle_at if own else at + dir * 0.8
	far = from.distance_to(end) if own else maxf(0.0, far - 0.8)
	if own and far > 0.5:
		dir = from.direction_to(end)
	var m := MeshInstance3D.new()
	m.mesh = _streak(Vector3(0.025, 0.025, 1.6))
	m.material_override = tracer_paint()
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(m)
	m.look_at_from_position(from, from + dir, Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT)
	flying.append([m, dir * 300.0, far / 300.0])
	if not own:
		flash(from, 1.2, 4)
		burst(from, dir, 5, 0.1, 0.35, 5, 14, Color(1, 0.8, 0.4, 1), Color(1, 0.3, 0.05, 0), true)
		play("pistol", at, -2)
	if on == 1:
		burst(from + dir * far, Vector3.UP, 5, 0.6, 0.45, 3, 30, Color(0.5, 0.44, 0.34, 0.6), Color(0.5, 0.45, 0.36, 0))
	elif on == 2:
		burst(from + dir * far, -dir, 8, 0.25, 0.09, 9, 50, Color(1, 0.8, 0.5, 1), Color(1, 0.4, 0.1, 0), true, 12)
		play("ricochet", from + dir * far, -12)

func grenade(d: Dictionary) -> void:
	var g := Grenade.new()
	g.id = d.id
	g.pos = d.pos
	g.vel = d.vel
	var n: Node3D = load("res://models/grenade.glb").instantiate()
	for m: MeshInstance3D in n.find_children("*", "MeshInstance3D", true, false):
		Person.paint(m, true)
	n.scale = Vector3.ONE * 1.5              # a little large, so that it can be seen
	add_child(n)
	n.global_position = g.pos
	grenades[g.id] = [g, n]
	play("step", g.pos, -4)

## Moves the thrown grenades as the server does. The server says where and when they explode.
func step_grenades(dt: float, terrain: Terrain, tanks: Array) -> void:
	for id: int in grenades.keys():
		var g: Grenade = grenades[id][0]
		var n: Node3D = grenades[id][1]
		var before := g.vel
		g.step(dt, terrain, tanks)
		if before.y < -2.0 and g.vel.y >= 0.0:
			play("step", g.pos, 0)
		n.global_position = g.pos + Vector3.UP * 0.08
		n.rotate_x(g.vel.length() * dt * 1.5)
		if g.fuse < -1.0:
			n.queue_free()
			grenades.erase(id)

static var _tracer: StandardMaterial3D
static func tracer_paint() -> StandardMaterial3D:
	if _tracer == null:
		_tracer = StandardMaterial3D.new()
		_tracer.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_tracer.albedo_color = Color(3.0, 1.9, 0.9)
	return _tracer

## Leave the print of both tracks on the ground. One mesh is reused in a circle, so it never grows.
func track_print(t: TankSim, gone: float) -> void:
	if marks == null:
		marks = MultiMesh.new()
		marks.transform_format = MultiMesh.TRANSFORM_3D
		var q := PlaneMesh.new()
		q.size = Vector2(1, 1)
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.06, 0.045, 0.03, 0.42)
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.roughness = 1.0
		m.render_priority = -1
		q.material = m
		marks.mesh = q
		marks.instance_count = 6000
		marks.visible_instance_count = 0
		var n := MultiMeshInstance3D.new()
		n.multimesh = marks
		n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		n.custom_aabb = AABB(Vector3.ONE * -100, Vector3.ONE * 3000)
		add_child(n)
	var w: float = t.spec.hull[0]
	for s: float in [-1.0, 1.0]:
		marks.set_instance_transform(next_mark, Transform3D(t.basis.scaled_local(Vector3(w * 0.15, 1, gone + 0.06)), t.pos + t.basis * Vector3(s * w * 0.415, 0.05, t.spec.hull[2] * 0.4 + signf(t.speed()) * gone * 0.5)))
		next_mark = (next_mark + 1) % marks.instance_count
		marks.visible_instance_count = maxi(marks.visible_instance_count, next_mark)

func _process(dt: float) -> void:
	for f: Array in flying.duplicate():
		f[0].position += f[1] * dt
		f[2] -= dt
		if f[2] <= 0.0:
			f[0].queue_free()
			flying.erase(f)
	for id: int in tracers.keys():
		var t: Dictionary = tracers[id]
		t.vel += Vector3.DOWN * Defs.GRAVITY * dt
		t.pos += t.vel * dt
		t.life -= dt
		if not t.get("heard", false) and t.pos.distance_to(t.get("from", t.pos)) > 40.0 and t.pos.distance_to(focus) < 14.0:
			t.heard = true
			play("whiz", focus, 2)
		var n: MeshInstance3D = t.node
		n.look_at_from_position(t.pos, t.pos + t.vel, Vector3.UP)
		if t.life <= 0.0:
			n.queue_free()
			tracers.erase(id)

# --- sound: everything is synthesized once at start -----------------------------

func make_sounds() -> void:
	var noise := RandomNumberGenerator.new()
	noise.seed = 3
	sounds.shot = _wave(1.5, func(t: float, s: Dictionary) -> float:
		s.lp = lerpf(s.get("lp", 0.0), noise.randf_range(-1, 1), clampf(0.75 * exp(-t * 7) + 0.03, 0, 1))
		return s.lp * exp(-t * 3.6) * 1.8 + sin(TAU * (48 * t + 9 * (1 - exp(-t * 14)))) * exp(-t * 7) * 0.9)
	sounds.boom = _wave(2.2, func(t: float, s: Dictionary) -> float:
		s.lp = lerpf(s.get("lp", 0.0), noise.randf_range(-1, 1), clampf(0.4 * exp(-t * 4) + 0.02, 0, 1))
		return s.lp * exp(-t * 2.0) * 2.6 + sin(TAU * 36 * t) * exp(-t * 4) * 0.8)
	sounds.thud = _wave(0.7, func(t: float, s: Dictionary) -> float:
		s.lp = lerpf(s.get("lp", 0.0), noise.randf_range(-1, 1), 0.12)
		return s.lp * exp(-t * 8) * 2.4)
	sounds.clang = _wave(1.0, func(t: float, _s: Dictionary) -> float:
		return (sin(TAU * 412 * t) + 0.7 * sin(TAU * 1093 * t) + 0.5 * sin(TAU * 1777 * t)) * exp(-t * 7) * 0.35 + noise.randf_range(-1, 1) * exp(-t * 60))
	sounds.ricochet = _wave(1.1, func(t: float, _s: Dictionary) -> float:
		return sin(TAU * (2300 * t - 760 * t * t)) * exp(-t * 3.5) * 0.35 * (1 + 0.5 * sin(t * 160)) + noise.randf_range(-1, 1) * exp(-t * 50) * 0.8)
	sounds.pierce = _wave(1.1, func(t: float, s: Dictionary) -> float:
		s.lp = lerpf(s.get("lp", 0.0), noise.randf_range(-1, 1), 0.35)
		return s.lp * exp(-t * 9) * 1.6 + (sin(TAU * 190 * t) + sin(TAU * 523 * t)) * exp(-t * 6) * 0.3)
	sounds.reload = _wave(0.35, func(t: float, _s: Dictionary) -> float:
		return noise.randf_range(-1, 1) * (exp(-t * 70) + (exp(-(t - 0.16) * 60) if t > 0.16 else 0.0)) * 0.5)
	sounds.mg = _wave(0.16, func(t: float, s: Dictionary) -> float:
		s.lp = lerpf(s.get("lp", 0.0), noise.randf_range(-1, 1), 0.5)
		return s.lp * exp(-t * 38) * 1.1 + sin(TAU * 120 * t) * exp(-t * 45) * 0.6)
	sounds.pistol = _wave(0.3, func(t: float, s: Dictionary) -> float:
		s.lp = lerpf(s.get("lp", 0.0), noise.randf_range(-1, 1), clampf(0.8 * exp(-t * 25) + 0.08, 0, 1))
		return s.lp * exp(-t * 20) * 1.5 + sin(TAU * 170 * t) * exp(-t * 40) * 0.5)
	sounds.tick = _wave(0.08, func(t: float, _s: Dictionary) -> float:
		return sin(TAU * 1900 * t) * exp(-t * 70) * 0.5)
	sounds.head = _wave(0.3, func(t: float, _s: Dictionary) -> float:
		return (sin(TAU * 2150 * t) + 0.6 * sin(TAU * 3380 * t)) * exp(-t * 18) * 0.45)
	sounds.whiz = _wave(0.5, func(t: float, s: Dictionary) -> float:
		s.lp = lerpf(s.get("lp", 0.0), noise.randf_range(-1, 1), clampf(0.7 - t * 1.2, 0.05, 1))
		return s.lp * exp(-pow((t - 0.12) * 11, 2)) * 1.4)
	sounds.wrench = _wave(0.3, func(t: float, _s: Dictionary) -> float:
		return (sin(TAU * 1450 * t) + sin(TAU * 2310 * t) * 0.6) * exp(-t * 26) * 0.35 + noise.randf_range(-1, 1) * exp(-t * 90) * 0.4)
	sounds.step = _wave(0.14, func(t: float, s: Dictionary) -> float:
		s.lp = lerpf(s.get("lp", 0.0), noise.randf_range(-1, 1), 0.2)
		return s.lp * exp(-t * 34) * 1.2)
	sounds.horn = _wave(1.3, func(t: float, _s: Dictionary) -> float:
		var v := 0.0
		for k in range(1, 7):
			v += sin(TAU * 196 * k * t) / k
		return v * 0.22 * clampf(t * 12, 0, 1) * clampf((1.3 - t) * 5, 0, 1))
	sounds.rumble = _wave(1.1, func(t: float, s: Dictionary) -> float:
		s.lp = lerpf(s.get("lp", 0.0), noise.randf_range(-1, 1), 0.05)
		return (s.lp * 2.0 + sin(TAU * 38 * t) * 0.3) * sin(PI * clampf(t / 1.1, 0, 1)))
	var engine := _wave(1.0, func(t: float, s: Dictionary) -> float:
		var beat := fposmod(t * 32.0, 1.0)
		s.lp = lerpf(s.get("lp", 0.0), noise.randf_range(-1, 1), 0.10)
		return (exp(-beat * 5) - 0.3) * 0.55 + sin(TAU * 64 * t) * 0.2 + s.lp * 0.5)
	engine.loop_mode = AudioStreamWAV.LOOP_FORWARD
	engine.loop_end = 22050
	sounds.engine = engine

func _wave(seconds: float, f: Callable) -> AudioStreamWAV:
	var rate := 22050
	var b := PackedByteArray()
	b.resize(int(seconds * rate) * 2)
	var state := {}
	for i in b.size() / 2:
		b.encode_s16(i * 2, int(clampf(f.call(float(i) / rate, state), -1, 1) * 30000))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.data = b
	return w

## A sound with no place: signals and the player's own tools.
func play_flat(what: String, loud: float) -> void:
	var p := AudioStreamPlayer.new()
	p.stream = sounds[what]
	p.volume_db = loud
	add_child(p)
	p.play()
	p.finished.connect(p.queue_free)

func play(what: String, at: Vector3, loud: float) -> void:
	if not sounds.has(what) or at.distance_to(listener) > 1200.0 or voices >= MOST_SOUNDS:
		return
	voices += 1
	var p := AudioStreamPlayer3D.new()
	p.stream = sounds[what]
	p.volume_db = loud
	p.unit_size = 45
	p.max_distance = 1200
	p.pitch_scale = randf_range(0.93, 1.07)
	add_child(p)
	p.global_position = at
	# sound needs time to arrive
	get_tree().create_timer(minf(at.distance_to(listener) / 340.0, 3.0) + 0.001).timeout.connect(p.play)
	p.finished.connect(func() -> void:
		voices -= 1
		p.queue_free())
