class_name TankView
extends Node3D
## Draws one tank. The shape is built from the tank's data, so what you see matches what shells hit.
## The small parts of each tank type are welded into a few meshes, made once and shared by every tank
## of that type: forty tanks of 200 loose parts each are far too much work for a graphics card.

var kind := -1
var friend := true
var spec: Dictionary
var turret_node: Node3D
var gun_node: Node3D
var body: Node3D                   # rocks on the suspension; tracks stay on the ground
var bands: Array[MeshInstance3D] = []
var loose: Array[MeshInstance3D] = []
var wheels: MeshInstance3D
var paint: ShaderMaterial
var painted: Array[MeshInstance3D] = []
var ember := 0.0                    # seconds since it was knocked out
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
var gear := 0                      # equipment on the outside, bits of Defs.GEAR
var fitted: Array[MeshInstance3D] = []

static var _models: Dictionary = {}   # tank type -> its welded meshes
static var _extras: Dictionary = {}   # one piece of equipment on one tank type -> its welded meshes
static var _paints: Dictionary = {}

## Friends are painted bright and enemies dark, on every player's own screen.
const BRIGHT := [[Color(0.80, 0.73, 0.52), Color(0.60, 0.58, 0.38)], [Color(0.78, 0.72, 0.54), Color(0.62, 0.50, 0.33)], [Color(0.80, 0.76, 0.62), Color(0.58, 0.58, 0.44)], [Color(0.82, 0.72, 0.48), Color(0.62, 0.48, 0.30)]]
const DARK := [[Color(0.085, 0.095, 0.085), Color(0.045, 0.05, 0.05)], [Color(0.085, 0.085, 0.09), Color(0.05, 0.045, 0.045)], [Color(0.075, 0.085, 0.095), Color(0.045, 0.045, 0.05)], [Color(0.095, 0.085, 0.075), Color(0.05, 0.05, 0.045)]]

func build(tank_kind: int, is_friend: bool) -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	kind = tank_kind
	friend = is_friend
	spec = Defs.tank(kind)
	bands.clear()
	loose.clear()
	painted.clear()
	fitted.clear()
	wrecked = false
	gear = 0
	paint = _paint(false)
	var m: Dictionary = _model()
	body = Node3D.new()
	add_child(body)
	turret_node = Node3D.new()
	turret_node.position = m.turret_at
	body.add_child(turret_node)
	gun_node = Node3D.new()
	turret_node.add_child(gun_node)
	painted = [_add(body, m.body, paint), _add(turret_node, m.turret, paint), _add(gun_node, m.gun, paint)]
	wheels = _add(self, m.wheels, _paint(true))
	painted.append(wheels)
	for side in 2:
		bands.append(_add(self, m.bands[side], _belt_paint(), Vector3(m.band_x[side], 0, 0)))
		loose.append(_add(self, m.loose[side], _belt_paint(), Vector3(m.band_x[side] * 1.12, 0, 0)))
		loose[side].visible = false
	var top: float = 0.45 + spec.hull[1]
	var hz: float = spec.hull[2] * 0.5
	smoke = Effects.smoke_loop()
	smoke.position = Vector3(0, top, hz * 0.55)
	body.add_child(smoke)
	fire = Effects.fire_loop()
	fire.position = Vector3(0, top, hz * 0.4)
	body.add_child(fire)
	dust = Effects.dust_loop(spec.hull[0])
	dust.position = Vector3(0, 0.2, hz)
	add_child(dust)

func _paint(rolling: bool) -> ShaderMaterial:
	var key := [kind, friend, wrecked, rolling]
	if not _paints.has(key):
		var m := ShaderMaterial.new()
		m.shader = load("res://shaders/%s.gdshader" % ("wheels" if rolling else "tank"))
		var tones: Array = (BRIGHT if friend else DARK)[kind]
		var sun := 0.74 if friend else 1.0      # bright paint must not turn white in the sun
		m.set_shader_parameter("paint", Color(tones[0].r * sun, tones[0].g * sun, tones[0].b * sun))
		m.set_shader_parameter("camo", Color(tones[1].r * sun, tones[1].g * sun, tones[1].b * sun))
		m.set_shader_parameter("dirt", 1.0 if friend else 0.35)      # pale mud would hide the dark paint
		m.set_shader_parameter("burnt", 0.92 if wrecked else 0.0)
		_paints[key] = m
	return _paints[key]

static func _belt_paint() -> ShaderMaterial:
	if not _paints.has("belt"):
		var m := ShaderMaterial.new()
		m.shader = load("res://shaders/track.gdshader")
		_paints.belt = m
	return _paints.belt

## The welded meshes of this tank type.
func _model() -> Dictionary:
	if not _models.has(kind):
		var hull := Node3D.new()
		var turret := Node3D.new()
		var gun := Node3D.new()
		var running := Node3D.new()
		var m := {"turret_at": Vector3(0, 0.45 + spec.hull[1] + spec.turret[1] * 0.5, spec.turret_z)}
		_hull(hull)
		_turret(hull, turret, gun, m.turret_at)
		_tracks(running, m)
		m.body = weld(hull)
		m.turret = weld(turret, m.turret_at.y)
		m.gun = weld(gun, m.turret_at.y)
		m.wheels = weld(running)
		for n: Node3D in [hull, turret, gun, running]:
			n.free()
		_models[kind] = m
	return _models[kind]

## Make every tank type ready, so that the first sight of one causes no hitch.
static func prepare() -> void:
	var v := TankView.new()
	for k in Defs.TANK_IDS.size():
		v.build(k, true)
	v.free()

func _hull(body: Node3D) -> void:
	var w: float = spec.hull[0]
	var h: float = spec.hull[1]
	var l: float = spec.hull[2]
	var track := w * 0.17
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
		_cylinder(body, Vector3(s * w * 0.2, shelf + h * 0.12, hz * 0.93), 0.08, 0.36, _plain(Color(0.14, 0.09, 0.07), 0.9), Vector3(PI / 2, 0, 0))     # exhaust
		_cylinder(body, Vector3(x, shelf + 0.09, hz * 0.45), 0.06, l * 0.3, _plain(Color(0.2, 0.16, 0.1), 0.9), Vector3(PI / 2, 0, 0))
	for i in 5:                        # engine grille
		_box(body, Vector3(0, y1 + 0.012, hz * (0.42 + i * 0.075)), Vector3(w * 0.42, 0.03, 0.07), _plain(Color(0.07, 0.07, 0.06), 0.7))
	_cylinder(body, Vector3(-w * 0.2, y1 + 0.02, -hz * 0.46), 0.26, 0.06, paint)                       # driver's hatch
	_box(body, Vector3(w * 0.2, y1 + 0.05, -hz * 0.55), Vector3(0.32, 0.12, 0.14), paint)

func _turret(body: Node3D, turret_node: Node3D, gun_node: Node3D, at: Vector3) -> void:
	var tw: float = spec.turret[0]
	var th: float = spec.turret[1]
	var tl: float = spec.turret[2]
	var fixed: bool = spec.traverse_deg < 90
	var shell_parent := body if fixed else turret_node
	var off := at if fixed else Vector3.ZERO
	# plan view, tapering toward the roof
	var a := 0.26 if kind != 2 else 0.18
	var plan := PackedVector2Array([Vector2(-tw * (0.5 - a), -tl * 0.5), Vector2(tw * (0.5 - a), -tl * 0.5), Vector2(tw * 0.5, -tl * 0.18), Vector2(tw * 0.5, tl * 0.25), Vector2(tw * 0.34, tl * 0.5), Vector2(-tw * 0.34, tl * 0.5), Vector2(-tw * 0.5, tl * 0.25), Vector2(-tw * 0.5, -tl * 0.18)])
	_add(shell_parent, _loft(plan, -th * 0.5, th * 0.5, 0.80), paint, off)
	if not fixed:
		_cylinder(body, at - Vector3(0, th * 0.5, 0), tw * 0.44, 0.1, paint)
		_box(turret_node, Vector3(0, -0.02, tl * 0.56), Vector3(tw * 0.6, th * 0.55, 0.3), paint)       # rear bin
	_cylinder(shell_parent, off + Vector3(-tw * 0.18, th * 0.5 + 0.09, tl * 0.12), 0.29, 0.2, paint)    # cupola
	_cylinder(shell_parent, off + Vector3(-tw * 0.18, th * 0.5 + 0.2, tl * 0.12), 0.24, 0.04, paint)
	_box(shell_parent, off + Vector3(tw * 0.2, th * 0.5 + 0.13, -tl * 0.1), Vector3(0.3, 0.24, 0.26), paint)   # optics
	_box(shell_parent, off + Vector3(tw * 0.2, th * 0.5 + 0.15, -tl * 0.1 - 0.13), Vector3(0.2, 0.1, 0.02), _plain(Color(0.1, 0.2, 0.25), 0.05))
	_cylinder(shell_parent, off + Vector3(tw * 0.3, th * 0.5 + 0.9, tl * 0.32), 0.012, 1.8, _plain(Color(0.05, 0.05, 0.05), 0.6))      # antenna
	var r: float = spec.barrel[1]
	var bl: float = spec.barrel[0]
	_box(gun_node, Vector3(0, 0, -tl * 0.5 - 0.02), Vector3(tw * 0.42, th * 0.6, 0.3), paint)           # mantlet
	_cylinder(gun_node, Vector3(0, 0, -tl * 0.5 - bl * 0.14), r * 1.5, bl * 0.28, paint, Vector3(PI / 2, 0, 0))
	_cylinder(gun_node, Vector3(0, 0, -tl * 0.5 - bl * 0.5), r, bl, paint, Vector3(PI / 2, 0, 0))
	_cylinder(gun_node, Vector3(0, 0, -tl * 0.5 - bl + 0.12), r * 1.65, 0.34 if kind != 0 else 0.16, paint, Vector3(PI / 2, 0, 0))
	_cylinder(gun_node, Vector3(0, 0, -tl * 0.5 - bl - 0.055), r * 0.8, 0.01, _plain(Color(0.01, 0.01, 0.01), 1), Vector3(PI / 2, 0, 0))
	_cylinder(gun_node, Vector3(tw * 0.25, 0, -tl * 0.5 - 0.3), 0.025, 0.4, _plain(Color(0.06, 0.06, 0.06), 0.5), Vector3(PI / 2, 0, 0))

func _tracks(running: Node3D, m: Dictionary) -> void:
	var w: float = spec.hull[0]
	var l: float = spec.hull[2]
	var track := w * 0.17
	m.bands = []
	m.loose = []
	m.band_x = []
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
		m.band_x.append(x)
		m.bands.append(_belt(path, track * 0.96, true))
		# the same belt lying on the ground behind the wheels, shown when the track is broken
		var flat := PackedVector2Array([Vector2(-hz * 0.4, 0.05), Vector2(hz * 0.8, 0.05), Vector2(hz * 1.25, 0.04), Vector2(hz * 1.9, 0.05)])
		m.loose.append(_belt(flat, track * 0.96, false))
		for k in count:
			var z := lerpf(-hz * 0.60, hz * 0.60, float(k) / (count - 1))
			_wheel(running, side, Vector3(x, 0.06 + r, z), r, track * 0.62, steel)
		_wheel(running, side, Vector3(x, 0.62, -hz * 0.84), 0.30, track * 0.6, steel)
		_wheel(running, side, Vector3(x, 0.62, hz * 0.84), 0.30, track * 0.6, steel)

func _wheel(running: Node3D, side: int, at: Vector3, r: float, width: float, steel: Material) -> void:
	var hub := Node3D.new()
	hub.position = at
	hub.set_meta("turns", Color(at.y, at.z, 1.0 / r, side))      # the shader rolls it about this axle
	running.add_child(hub)
	_cylinder(hub, Vector3.ZERO, r, width, _plain(Color(0.045, 0.045, 0.045), 0.95), Vector3(0, 0, PI / 2))
	_cylinder(hub, Vector3.ZERO, r * 0.78, width * 1.06, paint, Vector3(0, 0, PI / 2))
	_cylinder(hub, Vector3.ZERO, r * 0.25, width * 1.25, steel, Vector3(0, 0, PI / 2))
	for k in 6:
		var a := TAU * k / 6.0
		_cylinder(hub, Vector3(0, cos(a), sin(a)) * r * 0.52, r * 0.12, width * 1.1, _plain(Color(0.03, 0.03, 0.03), 0.9), Vector3(0, 0, PI / 2), 8)

## Follow a simulated tank.
func follow(s: TankSim, state: Dictionary, dt: float, offset := Vector3.ZERO, near := true) -> void:
	position = s.pos + offset
	basis = s.basis
	if not s.alive:
		if state.get("gear", gear) != gear:
			_fit(state.gear)
		if not wrecked:
			_wreck()
		ember += dt
		fire.emitting = near and ember < 30.0       # burns out, then only smokes a little
		smoke.emitting = near and ember < 90.0
		return
	if wrecked:
		_mend()
	if state.get("gear", 0) != gear:
		_fit(state.gear)
	turret_node.rotation.y = s.turret
	gun_node.rotation.x = maxf(s.gun if state.gun_state != Defs.BROKEN else -0.16, _lowest(s.turret))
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
	wheels.set_instance_shader_parameter("roll", Vector2(scroll[0], scroll[1]))
	smoke.emitting = near and (state.engine != Defs.OK or state.burning or state.get("leak", false))
	fire.emitting = near and state.burning
	dust.emitting = near and absf(v) > 2.0

## How far the barrel can sink before it touches the hull below it, for this direction of the turret.
func _lowest(turn: float) -> float:
	if spec.traverse_deg < 90:
		return -0.16
	var hx: float = spec.hull[0] * 0.49
	var hz: float = spec.hull[2] * 0.5
	var deck: float = hz * 0.80 - spec.turret_z if cos(turn) < 0.0 else hz * 0.60 + spec.turret_z      # to where the roof ends
	var far: float = minf(hx / maxf(absf(sin(turn)), 0.01), deck / maxf(absf(cos(turn)), 0.01))
	far = minf(far, spec.turret[2] * 0.5 + spec.barrel[0])
	return -maxf(0.0, atan((spec.turret[1] * 0.5 - spec.barrel[1] * 1.65 - 0.05) / far))

func kick() -> void:
	recoil = 1.0
	var a := turret_node.rotation.y
	rock_v += Vector2(cos(a), -sin(a)) * 0.45

func _wreck() -> void:
	wrecked = true
	ember = 0.0
	_repaint()
	turret_node.rotation += Vector3(0.12, 0.3, -0.16)
	turret_node.position += Vector3(0.25, 0.08, 0.1)
	gun_node.rotation.x = maxf(-0.14, _lowest(turret_node.rotation.y))
	smoke.emitting = true
	fire.emitting = true
	dust.emitting = false

## A new round: the same tank, whole again. Nothing is built anew, as forty may be mended at once.
func _mend() -> void:
	wrecked = false
	_repaint()
	turret_node.position = _model().turret_at
	turret_node.rotation = Vector3.ZERO
	gun_node.rotation = Vector3.ZERO
	recoil = 0.0
	rock = Vector2.ZERO
	rock_v = Vector2.ZERO
	last_speed = 0.0
	smoke.emitting = false
	fire.emitting = false

func _repaint() -> void:
	paint = _paint(false)
	for n in painted + fitted:
		n.material_override = paint
	wheels.material_override = _paint(true)

func set_fade(f: float) -> void:
	if absf(f - fade) < 0.01:
		return
	fade = f
	for n in find_children("*", "GeometryInstance3D", true, false):
		n.transparency = 1.0 - f

# --- equipment --------------------------------------------------------------------

func _has(id: String) -> bool:
	return gear >> Defs.GEAR.find(id) & 1 == 1

## Equipment keeps to the team's tone, so a bright tank stays bright and a dark one dark.
func _tone(c: Color, rough := 0.9) -> StandardMaterial3D:
	return _plain(c if friend else Color(c.r * 0.22, c.g * 0.22, c.b * 0.24), rough)

## Show what the crew has bolted, hung and tied to the outside.
func _fit(bits: int) -> void:
	gear = bits
	for n in fitted:
		n.queue_free()
	fitted.clear()
	for b in bands:
		b.scale.x = 1.3 if _has("wide_tracks") else 1.0
	for id: String in ["side_skirts", "front_plates", "track_links", "sandbags", "flash_hider", "periscope", "camo", "smoke"]:
		if gear & Defs.GEAR_SMOKE if id == "smoke" else _has(id):
			var m := _extra(id)
			for k in 3:
				if m[k]:
					var n := _add([body, turret_node, gun_node][k], m[k], paint)
					n.transparency = 1.0 - fade
					fitted.append(n)

## One piece of equipment as three welded meshes: on the hull, on the turret, on the gun.
func _extra(id: String) -> Array:
	var lift := 0.08 if _has("front_plates") and id in ["track_links", "sandbags"] else 0.0
	var key := [kind, friend, id, lift]
	if not _extras.has(key):
		var on_hull := Node3D.new()
		var on_turret := Node3D.new()
		var on_gun := Node3D.new()
		_make_extra(id, lift, on_hull, on_turret, on_gun)
		if spec.traverse_deg < 90 and on_turret.get_child_count():      # the "turret" is part of the hull
			on_turret.position = _model().turret_at
			on_hull.add_child(on_turret)
			on_turret = Node3D.new()
		_extras[key] = [weld(on_hull), weld(on_turret, _model().turret_at.y), weld(on_gun, _model().turret_at.y)]
		for n: Node3D in [on_hull, on_turret, on_gun]:
			n.free()
	return _extras[key]

func _make_extra(id: String, lift: float, on_hull: Node3D, on_turret: Node3D, on_gun: Node3D) -> void:
	var w: float = spec.hull[0]
	var h: float = spec.hull[1]
	var l: float = spec.hull[2]
	var hz := l * 0.5
	var tw: float = spec.turret[0]
	var th: float = spec.turret[1]
	var tl: float = spec.turret[2]
	var iron := _tone(Color(0.30, 0.27, 0.23), 0.7)
	if id == "side_skirts":
		for s: float in [-1.0, 1.0]:
			for k in 4:
				var z := (k - 1.5) * l * 0.205
				_box(on_hull, Vector3(s * (w * 0.5 + 0.09), 0.45 + h * 0.36, z), Vector3(0.03, h * 0.62, l * 0.197), paint, Vector3(0, 0, s * 0.03))
				_box(on_hull, Vector3(s * (w * 0.5 + 0.05), 0.45 + h * 0.66, z), Vector3(0.1, 0.05, 0.1), iron)
	# the sloped front plate of the hull, from its edge up to the roof
	var low := Vector3(0, 0.45 + h * 0.36, -hz * 0.97)
	var high := Vector3(0, 0.45 + h, -hz * 0.60)
	var up := (high - low).normalized()
	var out := Vector3(0, -up.z, up.y) * -1.0
	var tilt := Vector3(-atan2(up.y, up.z), 0, 0)
	var long := low.distance_to(high)
	if id == "front_plates":
		for s: float in [-1.0, 1.0]:
			_box(on_hull, (low + high) * 0.5 + out * 0.04 + Vector3(s * w * 0.155, 0, 0), Vector3(w * 0.30, 0.07, long * 0.9), paint, tilt)
			for e: float in [-0.35, 0.35]:
				_cylinder(on_hull, (low + high) * 0.5 + out * 0.08 + up * long * e + Vector3(s * w * 0.155, 0, 0), 0.035, 0.03, iron, tilt)
	if id == "track_links":
		for k in 7:
			var at := low.lerp(high, 0.2) + out * (lift + 0.05) + Vector3((k - 3) * w * 0.088, 0, 0)
			_box(on_hull, at, Vector3(w * 0.08, 0.07, long * 0.3), iron, tilt)
			_box(on_hull, at + out * 0.05, Vector3(w * 0.03, 0.08, long * 0.08), iron, tilt)
	if id == "sandbags":
		var sack := CapsuleMesh.new()
		sack.radius = 0.12
		sack.height = 0.52
		var cloth := _tone(Color(0.60, 0.52, 0.36))
		for row in 3:
			for k in 5 - row % 2:
				var at := low.lerp(high, 0.5 + row * 0.2) + out * (lift + 0.07)
				var bag := _add(on_hull, sack, cloth, at + Vector3((k - (4 - row % 2) * 0.5) * w * 0.135, 0, 0), Vector3(0, sin(k * 2.3 + row) * 0.12, PI / 2))
				bag.scale.x = 0.8
		for k in 3:                               # and along the turret's front corners
			for s: float in [-1.0, 1.0]:
				_add(on_turret, sack, cloth, Vector3(s * tw * 0.5, -th * 0.32 + k * 0.17, -tl * 0.02 + 0.05 * (k % 2)), Vector3(PI / 2, 0, 0))
	if id == "flash_hider":
		var cone := CylinderMesh.new()
		cone.top_radius = spec.barrel[1] * 1.2
		cone.bottom_radius = spec.barrel[1] * 2.6
		cone.height = 0.5
		cone.cap_bottom = false
		var m := _tone(Color(0.22, 0.20, 0.18), 0.6)
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		_add(on_gun, cone, m, Vector3(0, 0, -tl * 0.5 - spec.barrel[0] - 0.2), Vector3(PI / 2, 0, 0))
	if id == "periscope":
		var at := Vector3(-tw * 0.18, th * 0.5 + 0.22, tl * 0.12)
		_cylinder(on_turret, at + Vector3(0, 0.12, 0), 0.07, 0.3, iron)
		_box(on_turret, at + Vector3(0, 0.32, 0), Vector3(0.34, 0.17, 0.2), paint)
		for s: float in [-1.0, 1.0]:
			_box(on_turret, at + Vector3(s * 0.08, 0.32, -0.105), Vector3(0.11, 0.1, 0.02), _plain(Color(0.08, 0.2, 0.28), 0.05))
	if id == "smoke":
		for s: float in [-1.0, 1.0]:
			for k in 3:
				_cylinder(on_turret, Vector3(s * (tw * 0.42 + k * 0.05), th * 0.1, -tl * 0.30 + k * 0.17), 0.055, 0.32, iron, Vector3(-0.9, -s * (0.25 + k * 0.2), 0))
	if id == "camo":
		_net(on_turret, on_hull, tw, th, tl, w, hz)

## Strips of cloth tied over the turret and the rear deck.
func _net(on_turret: Node3D, on_hull: Node3D, tw: float, th: float, tl: float, w: float, hz: float) -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 3
	var tones := [Color(0.33, 0.33, 0.18), Color(0.47, 0.41, 0.26), Color(0.26, 0.28, 0.16)]
	for place in 2:
		for t in 3:
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			for k in 110:
				var at: Vector3
				var u := r.randf_range(-1.0, 1.0)
				var v := r.randf_range(-1.0, 1.0)
				if place == 1:
					at = Vector3(u * w * 0.44, 0.45 + spec.hull[1] + 0.05, hz * (0.62 + v * 0.2))
				elif k % 3 == 0:
					at = Vector3(u * tw * 0.40, th * 0.5 + 0.03, v * tl * 0.42)
				else:                             # hanging down the sides
					var fall := r.randf()
					at = Vector3(signf(u) * tw * lerpf(0.42, 0.53, fall), th * (0.5 - fall * 0.75), v * tl * 0.32)
				var turn := Basis.from_euler(Vector3(r.randf_range(-0.5, 0.5), r.randf() * TAU, r.randf_range(-0.5, 0.5)))
				if place == 0 and k % 3 != 0:
					turn = Basis(Vector3.BACK, PI / 2) * turn
				var a := r.randf_range(0.09, 0.19)
				var b := r.randf_range(0.03, 0.06)
				var q := [Vector3(-a, 0, 0), Vector3(0, 0.03, -b), Vector3(a, 0, 0), Vector3(0, 0.03, b)]
				for i: int in [0, 1, 2, 0, 2, 3]:
					st.set_normal(Vector3.UP)
					st.add_vertex(at + turn * q[i])
			var m := _tone(tones[t])
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			_add(on_turret if place == 0 else on_hull, st.commit(), m)

# --- mesh helpers -------------------------------------------------------------

## Join all parts below `root` into one mesh for tank.gdshader. Color holds a part's own color and
## roughness, or alpha 1 where the tank's paint goes; CUSTOM0 is the place within the part, for the pattern.
## `lift` is how high the piece sits on the tank: the paint shader puts mud low down and keeps the camouflage in one pattern.
static func weld(root: Node3D, lift := 0.0) -> ArrayMesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var c := PackedColorArray()
	var own := PackedFloat32Array()
	var axle := PackedFloat32Array()
	var index := PackedInt32Array()
	var todo: Array = [[root, Transform3D.IDENTITY, Color(0, 0, 0, 0)]]
	while todo:
		var it: Array = todo.pop_back()
		var part := it[0] as MeshInstance3D
		var at: Transform3D = it[1]
		var turns: Color = it[0].get_meta("turns", it[2])
		for child: Node3D in it[0].get_children():
			todo.append([child, at * child.transform, turns])
		if part == null:
			continue
		var plain := part.material_override as StandardMaterial3D
		var a := part.mesh.surface_get_arrays(0)
		var points: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		for back in 2 if plain and plain.cull_mode == BaseMaterial3D.CULL_DISABLED else 1:      # cloth has two sides
			var first := v.size()
			v.append_array(at * points)
			n.append_array(Transform3D(at.basis.inverse().transposed(), Vector3.ZERO).scaled(Vector3.ONE * (1 - back * 2)) * (a[Mesh.ARRAY_NORMAL] as PackedVector3Array))
			own.append_array((at.translated(Vector3.UP * lift) * points).to_byte_array().to_float32_array())
			var tone := PackedColorArray()
			tone.resize(points.size())
			tone.fill(Color(plain.albedo_color, plain.roughness * 0.8) if plain else Color.WHITE)
			c.append_array(tone)
			var hub := PackedColorArray()
			hub.resize(points.size())
			hub.fill(turns)
			axle.append_array(hub.to_byte_array().to_float32_array())
			var i := PackedInt32Array(a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] else range(points.size()))
			for k in i.size():
				i[k] += first
			if back:
				i.reverse()
			index.append_array(i)
	if v.is_empty():
		return null
	var all := []
	all.resize(Mesh.ARRAY_MAX)
	all[Mesh.ARRAY_VERTEX] = v
	all[Mesh.ARRAY_NORMAL] = n
	all[Mesh.ARRAY_COLOR] = c
	all[Mesh.ARRAY_CUSTOM0] = own
	all[Mesh.ARRAY_CUSTOM1] = axle
	all[Mesh.ARRAY_INDEX] = index
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, all, [], {}, Mesh.ARRAY_CUSTOM_RGB_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT | Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
	return m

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

func _cylinder(parent: Node3D, at: Vector3, r: float, length: float, mat: Material, turn := Vector3.ZERO, sides := 16) -> void:
	var m := CylinderMesh.new()
	m.top_radius = r
	m.bottom_radius = r
	m.height = length
	m.radial_segments = sides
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

## Side profile {z, y}, listed front-bottom, up, back; extruded across x. The faces look outward.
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
		_face(st, [a[i], b[i], b[j], a[j]])
	_face(st, b)
	a.reverse()
	_face(st, a)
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
