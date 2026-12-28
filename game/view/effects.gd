class_name Effects
extends Node3D
## Smoke, fire, flashes, shell tracers and sounds.

static var _puff: Texture2D
static var _curve: Curve
var tracers: Dictionary = {}       # shell id -> {node, pos, vel}
var craters: Array[Decal] = []
var sounds: Dictionary = {}
var listener := Vector3.ZERO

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
		_curve.add_point(Vector2(0, 0.35))
		_curve.add_point(Vector2(1, 1))
	return _puff

static func _particles(amount: int, life: float, size: float, from: Color, to: Color, glow := false) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	var q := QuadMesh.new()
	q.size = Vector2.ONE * size
	var m := StandardMaterial3D.new()
	m.albedo_texture = puff()
	m.vertex_color_use_as_albedo = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED if glow else BaseMaterial3D.SHADING_MODE_PER_VERTEX
	m.proximity_fade_enabled = true
	m.proximity_fade_distance = 0.6
	if glow:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	q.material = m
	p.mesh = q
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.amount = amount
	p.lifetime = life
	p.scale_amount_curve = _curve
	p.angle_min = -180
	p.angle_max = 180
	var g := Gradient.new()
	g.set_color(0, from)
	g.set_color(1, to)
	p.color_ramp = g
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
	get_tree().create_timer(life + 0.4).timeout.connect(p.queue_free)

func flash(at: Vector3, energy: float, reach: float) -> void:
	var o := OmniLight3D.new()
	o.light_color = Color(1, 0.75, 0.4)
	o.light_energy = energy
	o.omni_range = reach
	add_child(o)
	o.global_position = at
	var t := create_tween()
	t.tween_property(o, "light_energy", 0.0, 0.16)
	t.tween_callback(o.queue_free)

func muzzle(at: Vector3, dir: Vector3) -> void:
	flash(at, 7, 16)
	burst(at, dir, 14, 0.13, 1.6, 12, 14, Color(1, 0.8, 0.4, 1), Color(1, 0.3, 0.05, 0), true)
	burst(at, dir, 18, 1.5, 2.0, 9, 28, Color(0.42, 0.41, 0.39, 0.45), Color(0.45, 0.44, 0.42, 0))
	burst(at + Vector3.DOWN * 1.4, Vector3.UP, 14, 1.3, 2.6, 5, 85, Color(0.36, 0.31, 0.24, 0.3), Color(0.38, 0.34, 0.27, 0))
	play("shot", at, 6)

func shell(id: int, at: Vector3, vel: Vector3) -> void:
	var m := MeshInstance3D.new()
	var c := BoxMesh.new()
	c.size = Vector3(0.09, 0.09, 7.0)
	m.mesh = c
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(3.0, 1.9, 0.9)
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(m)
	tracers[id] = {"node": m, "pos": at, "vel": vel, "life": 6.0}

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
	if d.he:
		explosion(at, 0.8)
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

func _process(dt: float) -> void:
	for id: int in tracers.keys():
		var t: Dictionary = tracers[id]
		t.vel += Vector3.DOWN * Defs.GRAVITY * dt
		t.pos += t.vel * dt
		t.life -= dt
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

func play(what: String, at: Vector3, loud: float) -> void:
	if not sounds.has(what):
		return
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
	p.finished.connect(p.queue_free)
