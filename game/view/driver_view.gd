class_name DriverView
extends Node3D
## Draws a driver on foot.

var friend := true
var legs: Array[Node3D] = []
var arms: Array[Node3D] = []
var trunk: Node3D
var walk := 0.0
var fade := 1.0
var low := 0.0                    # 0 standing, 1 crouched
var flat := 0.0                   # 1 lying down
var step_sound := 0.0
var last := Vector3.INF
var pistol: Node3D
var aim_yaw := 0.0
var aim_left := 0.0               # seconds the pistol stays up after a shot
var throw_left := 0.0

func build(is_friend: bool) -> void:
	friend = is_friend
	var cloth := _paint(Color(0.66, 0.58, 0.40) if friend else Color(0.09, 0.09, 0.10))
	var trousers := _paint(Color(0.48, 0.42, 0.30) if friend else Color(0.06, 0.06, 0.065))
	var skin := _paint(Color(0.66, 0.47, 0.36))
	var boots := _paint(Color(0.06, 0.05, 0.04))
	trunk = Node3D.new()
	add_child(trunk)
	_part(trunk, Vector3(0, 1.18, 0), 0.19, 0.62, cloth)
	_part(trunk, Vector3(0, 0.95, 0), 0.17, 0.36, trousers)
	_ball(trunk, Vector3(0, 1.62, 0), 0.115, skin)
	_ball(trunk, Vector3(0, 1.67, 0.015), 0.135, _paint(Color(0.17, 0.11, 0.07) if friend else Color(0.03, 0.03, 0.03)))      # leather helmet
	for s: float in [-1.0, 1.0]:
		var leg := Node3D.new()
		leg.position = Vector3(s * 0.1, 0.88, 0)
		add_child(leg)
		_part(leg, Vector3(0, -0.4, 0), 0.085, 0.86, trousers)
		_part(leg, Vector3(0, -0.8, -0.05), 0.075, 0.2, boots)
		legs.append(leg)
		var arm := Node3D.new()
		arm.position = Vector3(s * 0.25, 1.42, 0)
		trunk.add_child(arm)
		_part(arm, Vector3(0, -0.28, 0), 0.06, 0.62, cloth)
		_ball(arm, Vector3(0, -0.6, 0), 0.06, skin)
		arms.append(arm)
	pistol = Node3D.new()              # in the right hand; the arm hangs down, so "down" is where it points
	pistol.position = Vector3(0, -0.63, 0)
	arms[1].add_child(pistol)
	var steel := _paint(Color(0.05, 0.05, 0.055))
	for part: Array in [[Vector3(0, -0.09, -0.06), Vector3(0.035, 0.22, 0.05)], [Vector3(0, -0.01, 0.0), Vector3(0.032, 0.05, 0.12)]]:
		var box := BoxMesh.new()
		box.size = part[1]
		_put(pistol, box, part[0], steel)

## Hold the pistol up toward `dir` for a moment, or swing the other arm for a throw.
func shoot(dir: Vector3) -> void:
	aim_yaw = atan2(-dir.x, -dir.z)
	aim_left = 0.9

func throw(dir: Vector3) -> void:
	aim_yaw = atan2(-dir.x, -dir.z)
	aim_left = 0.6
	throw_left = 0.6

func follow(man: DriverSim, working: bool, dt: float, offset := Vector3.ZERO) -> bool:
	var at := man.pos + offset
	var speed := 0.0 if last == Vector3.INF else minf(Vector2(at.x - last.x, at.z - last.z).length() / maxf(dt, 0.001), 7.0)
	last = at
	low = move_toward(low, 1.0 if man.stance == DriverSim.CROUCH or working else 0.0, dt * 4)
	flat = move_toward(flat, 1.0 if man.stance == DriverSim.PRONE else 0.0, dt * 3)
	position = at
	aim_left = maxf(0.0, aim_left - dt)
	throw_left = maxf(0.0, throw_left - dt)
	rotation = Vector3(-flat * PI * 0.5, aim_yaw if aim_left > 0.0 else man.yaw, 0)
	position.y += flat * 0.18 - low * 0.38
	walk += speed * dt * 2.4
	var swing := sin(walk) * clampf(speed * 0.18, 0, 0.75)
	for i in 2:
		var s := -1.0 if i == 0 else 1.0
		legs[i].rotation.x = swing * s + low * 0.9 * (1.0 if i == 0 else -0.25)
		arms[i].rotation.x = -swing * s + (1.25 + sin(Time.get_ticks_msec() * 0.012 + i * 2) * 0.35 if working else 0.0)
	trunk.rotation.x = -low * 0.35
	var ahead := PI * 0.5 + low * 0.35 + flat * PI * 0.5
	if throw_left > 0.0:
		arms[0].rotation.x = lerpf(0.5, 3.0, throw_left / 0.6)
	elif aim_left > 0.0:
		arms[1].rotation.x = ahead
	pistol.visible = not working
	step_sound += speed * dt
	if step_sound > 1.6:
		step_sound = 0.0
		return true
	return false

## Lying dead on the ground.
func fall(at: Vector3, yaw: float) -> void:
	position = at + Vector3.UP * 0.16
	rotation = Vector3(-PI * 0.5, yaw, 0)
	arms[0].rotation.x = 2.4
	arms[1].rotation.z = 0.9
	legs[0].rotation.z = -0.3

func set_fade(f: float) -> void:
	fade = f
	for n in find_children("*", "GeometryInstance3D", true, false):
		n.transparency = 1.0 - f

func _paint(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.95
	return m

func _part(parent: Node3D, at: Vector3, r: float, h: float, m: Material) -> void:
	var c := CapsuleMesh.new()
	c.radius = r
	c.height = maxf(h, r * 2)
	c.radial_segments = 10
	c.rings = 3
	_put(parent, c, at, m)

func _ball(parent: Node3D, at: Vector3, r: float, m: Material) -> void:
	var c := SphereMesh.new()
	c.radius = r
	c.height = r * 2
	c.radial_segments = 12
	c.rings = 6
	_put(parent, c, at, m)

func _put(parent: Node3D, mesh: Mesh, at: Vector3, m: Material) -> void:
	var n := MeshInstance3D.new()
	n.mesh = mesh
	n.material_override = m
	n.position = at
	parent.add_child(n)
