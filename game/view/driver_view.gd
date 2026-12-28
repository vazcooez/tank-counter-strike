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

func follow(man: DriverSim, working: bool, dt: float, offset := Vector3.ZERO) -> bool:
	var at := man.pos + offset
	var speed := 0.0 if last == Vector3.INF else minf(Vector2(at.x - last.x, at.z - last.z).length() / maxf(dt, 0.001), 7.0)
	last = at
	low = move_toward(low, 1.0 if man.stance == DriverSim.CROUCH or working else 0.0, dt * 4)
	flat = move_toward(flat, 1.0 if man.stance == DriverSim.PRONE else 0.0, dt * 3)
	position = at
	rotation = Vector3(-flat * PI * 0.5, man.yaw, 0)
	position.y += flat * 0.18 - low * 0.38
	walk += speed * dt * 2.4
	var swing := sin(walk) * clampf(speed * 0.18, 0, 0.75)
	for i in 2:
		var s := -1.0 if i == 0 else 1.0
		legs[i].rotation.x = swing * s + low * 0.9 * (1.0 if i == 0 else -0.25)
		arms[i].rotation.x = -swing * s + (1.25 + sin(Time.get_ticks_msec() * 0.012 + i * 2) * 0.35 if working else 0.0)
	trunk.rotation.x = -low * 0.35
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
