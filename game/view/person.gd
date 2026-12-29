class_name Person
extends Node3D
## The human model of a crewman, posed by calculation: legs that step, arms that hold what is in the hands.
## The bones have no rotation at rest, so a pose is a set of directions. Made by tools/person/make_person.py.

const SIDES: Array[String] = ["L", "R"]
var sk: Skeleton3D
var body: MeshInstance3D
var sleeves: MeshInstance3D       # only the arms, for the player's own view
var gun: Node3D
var grenade: Node3D
var wrench: Node3D
var bone := {}                    # name -> number
var rest := {}                    # name -> place at rest
var turn := {}                    # name -> rotation in the pose, in model space
var place := {}                   # name -> place in the pose
var up_of := {}                   # name -> parent's name
var palm := {}                    # side -> rest basis of the hand: fingers, thumb side, out of the palm
var walk := 0.0

var mine := false                 # the hands of the player who is looking

static var _paints := {}

func build(friend: bool, own_arms := false) -> void:
	var scene: Node3D = load("res://models/person.glb").instantiate()
	add_child(scene)
	sk = scene.find_children("*", "Skeleton3D", true, false)[0]
	for m: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		if m.name.begins_with("arms"):
			sleeves = m
		else:
			body = m
	var hide := body if own_arms else sleeves
	hide.get_parent().remove_child(hide)
	hide.free()
	mine = own_arms
	paint(sleeves if own_arms else body, friend, mine)
	for i in sk.get_bone_count():
		var n := sk.get_bone_name(i)
		bone[n] = i
		rest[n] = sk.get_bone_global_rest(i).origin
		turn[n] = Quaternion.IDENTITY
		up_of[n] = sk.get_bone_name(sk.get_bone_parent(i)) if sk.get_bone_parent(i) >= 0 else ""
	for s in SIDES:
		var ahead: Vector3 = (rest["f31_" + s] - rest["hand_" + s]).normalized()
		var side: Vector3 = rest["f21_" + s] - rest["f51_" + s]
		palm[s] = _frame(ahead, side)
	gun = _thing("pistol")
	grenade = _thing("grenade")
	grenade.visible = false
	wrench = _thing("wrench")
	wrench.visible = false
	_grip("R", [[0.35, 0.75, 0.5], [0.85, 1.3, 0.9], [0.9, 1.35, 0.9], [0.95, 1.35, 0.9]], [[0.40, 0.35], [-0.2, 0.35], [-0.1, 0.2]])
	_grip("L", [[0.75, 1.15, 0.6], [0.8, 1.15, 0.6], [0.85, 1.15, 0.6], [0.9, 1.15, 0.6]], [[0.15, 0.4], [-0.1, 0.3], [0.0, 0.1]])

func _thing(what: String) -> Node3D:
	var n: Node3D = load("res://models/%s.glb" % what).instantiate()
	add_child(n)
	for m: MeshInstance3D in n.find_children("*", "MeshInstance3D", true, false) + ([n] if n is MeshInstance3D else []):
		paint(m, true, mine)
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if mine else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return n

## Every person of a side shares the same few materials.
static func paint(m: MeshInstance3D, friend: bool, near := false) -> void:
	for i in m.mesh.get_surface_count():
		var from: StandardMaterial3D = m.mesh.surface_get_material(i)
		var key := "%s%s%s" % [from.resource_name, friend, near]
		if not _paints.has(key):
			var p: StandardMaterial3D = from.duplicate()
			p.vertex_color_use_as_albedo = true
			p.vertex_color_is_srgb = true
			p.disable_receive_shadows = near          # or the player's own head would shade the hands
			match from.resource_name:
				"cloth":
					p.albedo_color = Color(0.80, 0.71, 0.49) if friend else Color(0.21, 0.21, 0.23)
					p.albedo_texture = load("res://textures/cloth_color.jpg")
					p.normal_enabled = true
					p.normal_texture = load("res://textures/cloth_bump.jpg")
					p.normal_scale = 0.8
				"helmet":
					p.albedo_color = Color(0.46, 0.33, 0.22) if friend else Color(0.12, 0.11, 0.11)
				"skin":
					p.albedo_color = Color(0.74, 0.70, 0.68)
					p.rim_enabled = true          # a little light through the edges, as skin has
					p.rim = 0.12
					p.rim_tint = 0.6
			_paints[key] = p
		m.set_surface_override_material(i, _paints[key])

static func _frame(ahead: Vector3, side: Vector3) -> Basis:
	var x := ahead.normalized()
	var z := x.cross(side).normalized()
	return Basis(x, z.cross(x), z)

## Close the fingers: angles of the three joints of index to little finger, then the thumb.
func _grip(s: String, fingers: Array, thumb: Array) -> void:
	var b: Basis = palm[s]
	var out := b.z if (b.z.x < 0.0) == (s == "R") else -b.z          # the way the palm faces: toward the body
	for f in 4:
		for k in 3:
			_curl("f%d%d_%s" % [f + 2, k + 1, s], b.x, out, fingers[f][k])
	for k in 3:                          # the thumb: first across the palm, then forward along the thing held
		var t: Vector3 = (rest["f13_" + s] - rest["f11_" + s] as Vector3).normalized()
		sk.set_bone_pose_rotation(bone["f1%d_%s" % [k + 1, s]], Quaternion(t.cross(out).normalized(), thumb[k][0]) * Quaternion(t.cross(b.x).normalized(), thumb[k][1]))

func _curl(n: String, ahead: Vector3, out: Vector3, much: float) -> void:
	sk.set_bone_pose_rotation(bone[n], Quaternion(ahead.cross(out).normalized(), much))

# --- posing ----------------------------------------------------------------------

func _start(hips: Vector3, lean: Quaternion) -> void:
	place["hips"] = hips
	turn["hips"] = lean

func _joint(n: String, q: Quaternion) -> void:
	var u: String = up_of[n]
	place[n] = place[u] + turn[u] * (rest[n] - rest[u] as Vector3)
	turn[n] = q

## Bend a limb so that its end reaches `to`; the middle joint points along `pole`.
func _limb(a: String, b: String, c: String, to: Vector3, pole: Vector3, rest_pole: Vector3) -> void:
	_joint(a, Quaternion.IDENTITY)
	var from: Vector3 = place[a]
	var l1: float = rest[a].distance_to(rest[b])
	var l2: float = rest[b].distance_to(rest[c])
	var way := to - from
	var d := clampf(way.length(), absf(l1 - l2) + 0.02, (l1 + l2) * 0.998)
	way = way.normalized()
	pole = (pole - way * pole.dot(way)).normalized()
	var along := (l1 * l1 - l2 * l2 + d * d) / (2.0 * d)
	var mid := from + way * along + pole * sqrt(maxf(0.0, l1 * l1 - along * along))
	var end := from + way * d
	turn[a] = (_frame(mid - from, pole) * _frame(rest[b] - rest[a], rest_pole).transposed()).get_rotation_quaternion()
	_joint(b, (_frame(end - mid, pole) * _frame(rest[c] - rest[b], rest_pole).transposed()).get_rotation_quaternion())

## The hand at the end of the arm: where the fingers point and where the thumb side is.
func _hand(s: String, wrist: Vector3, ahead: Vector3, thumb_side: Vector3, elbow: Vector3) -> void:
	_joint("clavicle_" + s, turn["chest"])
	_limb("arm_" + s, "fore_" + s, "hand_" + s, wrist, elbow, Vector3(0, -0.5, 1))
	_joint("hand_" + s, (_frame(ahead, thumb_side) * (palm[s] as Basis).transposed()).get_rotation_quaternion())

## Both hands on the pistol at `at` (model space), which points along `aim`.
func hold_gun(at: Vector3, aim: Basis) -> void:
	gun.transform = Transform3D(aim, at)
	_hand("R", at + aim * Vector3(0.032, 0.006, 0.090), aim * Vector3(-0.10, -0.12, -1), aim * Vector3(0, 1, -0.15), Vector3(0.7, -1, 0.2))
	if not free_left:
		_hand("L", at + aim * Vector3(-0.045, -0.040, 0.074), aim * Vector3(0.42, 0.02, -1), aim * Vector3(-0.1, 1, 0.1), Vector3(-0.7, -1, 0.2))

var free_left := false

func apply() -> void:
	for n: String in turn:
		if n[0] == "f" and n[1].is_valid_int():
			continue
		var u: String = up_of[n]
		sk.set_bone_pose_rotation(bone[n], (turn[u] as Quaternion).inverse() * (turn[n] as Quaternion) if u else turn[n])
	sk.set_bone_pose_position(bone["hips"], place["hips"])

## The whole body. All in the model's own space: -z is ahead, feet at 0.
## go: speed over the ground (sideways, ahead as -z); low 0..1 crouched; flat 0..1 lying; lift above the ground.
func pose(go: Vector3, low: float, flat: float, lift: float, pitch: float, kick: float, throwing: float, working: bool, dt: float) -> void:
	var v := Vector2(go.x, go.z).length()
	var fast := clampf((v - 1.0) / 4.0, 0.0, 1.0)
	var beat := lerpf(1.0, 1.55, fast)
	var held := lerpf(0.6, 0.38, fast)                       # share of a step that the foot is on the ground
	var stride := minf(v * held / beat, 1.25)
	var moves := clampf(v * 1.5, 0.0, 1.0)
	walk = fposmod(walk + beat * dt * moves, 1.0)
	var way := go.normalized() if v > 0.05 else Vector3.FORWARD
	var air := clampf(lift * 3.0, 0.0, 1.0)
	low = maxf(low, air * 0.15)
	var bob := absf(sin(walk * TAU)) * 0.045 * moves * (1.0 - flat)
	var lean := -0.05 * fast * 2.0 * -way.z - low * 0.22
	var hips: Vector3 = rest["hips"] + Vector3(0, -0.035 - low * 0.40 + bob - fast * 0.04, low * 0.10)
	_start(hips, Quaternion(Vector3.RIGHT, lean * 0.6) * Quaternion(Vector3.UP, sin(walk * TAU) * 0.10 * moves))
	var tilt := pitch * (1.0 - flat)
	_joint("spine", Quaternion(Vector3.RIGHT, lean + tilt * 0.15))
	_joint("chest", Quaternion(Vector3.RIGHT, lean * 1.1 + tilt * 0.35))
	_joint("neck", Quaternion(Vector3.RIGHT, tilt * 0.55 + flat * 0.45))
	_joint("head", Quaternion(Vector3.RIGHT, tilt * 0.8 + flat * 0.95 + (-0.45 if working else 0.0)))
	for i in 2:
		var s := SIDES[i]
		var out := -1.0 if i == 0 else 1.0
		var foot: Vector3 = rest["foot_" + s]
		foot.x = out * lerpf(0.11, 0.15, low)
		foot.z += lerpf(0.0, -0.24 if i == 0 else 0.22, low) * (1.0 - moves * 0.6) + (-0.07 if i == 0 else 0.07) * (1.0 - moves)
		var t := fposmod(walk + i * 0.5, 1.0)
		var step := 0.0
		var raise := 0.0
		var toe := 0.0
		if t < held:
			step = lerpf(0.5, -0.5, t / held)
			toe = -maxf(0.0, t / held - 0.6) * 1.1
		else:
			var k := (t - held) / (1.0 - held)
			step = lerpf(-0.5, 0.5, smoothstep(0.0, 1.0, k))
			raise = sin(PI * k) * lerpf(0.10, 0.26, fast) + sin(PI * minf(k * 1.6, 1.0)) * 0.12 * fast
			toe = lerpf(-0.75, 0.25, k)
		foot += way * step * stride * (1.0 - flat * 0.7)
		foot.y += raise * moves + air * (0.22 if i == 0 else 0.10) + (0.07 * low if i == 1 else 0.0)
		toe = toe * moves * (1.0 - flat) - (0.55 * low * (1.0 - moves) if i == 1 else 0.0) - flat * 1.0
		_joint("thigh_" + s, Quaternion.IDENTITY)
		_limb("thigh_" + s, "shin_" + s, "foot_" + s, foot, Vector3(out * (0.15 + flat * 0.8), 0.0, -1), Vector3(0, 0, -1))
		_joint("foot_" + s, Quaternion(Vector3.RIGHT, toe) * Quaternion(Vector3.UP, -out * 0.12))
	var eyes: Vector3 = place["head"] + turn["head"] * Vector3(0, 0.09, -0.06)
	# lying down, "ahead" along the ground is "up" in the model
	var aim := Basis(Vector3.RIGHT, pitch + kick * 0.25 + flat * PI * 0.5)
	free_left = throwing > 0.0
	gun.visible = not working
	wrench.visible = working
	if working:
		use_wrench(eyes + Vector3(0.02, -0.26, -0.42), Basis.IDENTITY)
	else:
		hold_gun(eyes + aim * Vector3(0.035, -0.10 - bob + flat * 0.02, -0.44 + kick * 0.04 + flat * 0.14), aim)
		if free_left:
			swing(eyes, aim, throwing)
	apply()

## Turning a nut: the right hand swings the wrench, the left one steadies the part.
func use_wrench(at: Vector3, aim: Basis) -> void:
	var swings := sin(Time.get_ticks_msec() * 0.006)
	var hold := aim * Basis(Vector3.RIGHT, 0.25 + swings * 0.4) * Basis(Vector3.UP, 0.25)
	wrench.transform = Transform3D(hold, at + aim * Vector3(0.08, swings * 0.05, 0.0))
	_hand("R", wrench.position + hold * Vector3(0.02, -0.005, 0.10), hold * Vector3(-0.1, -0.1, -1), hold * Vector3(0, 1, -0.15), Vector3(0.8, -1, 0.2))
	_hand("L", at + aim * Vector3(-0.13, -0.02, -0.02), aim * Vector3(0.45, 0.05, -1), aim * Vector3(0.4, 1, 0), Vector3(-0.8, -1, 0.2))

## The left arm throws: k runs from 1 (drawn back) to 0 (let go, in front).
func swing(eyes: Vector3, aim: Basis, k: float) -> void:
	var at := Vector3(-0.30, 0.16, 0.12).lerp(Vector3(-0.10, -0.02, -0.52), smoothstep(0.0, 1.0, 1.0 - k)) + Vector3.UP * sin(PI * k) * 0.12
	_hand("L", eyes + aim * at, aim * Vector3(0.1, lerpf(-0.4, 1.0, k), -0.7), aim * Vector3(0.9, 0.3, 0.2), Vector3(-1, -0.4, 0.3))
	grenade.visible = k > 0.45
	grenade.transform = Transform3D(aim, place["hand_L"] + (turn["hand_L"] as Quaternion) * (palm["L"] as Basis).x * 0.09 + aim * Vector3(0.03, 0, 0))

## Lying dead on the back, arms and legs where they fell.
func limp() -> void:
	_start(rest["hips"], Quaternion.IDENTITY)
	for n: String in ["spine", "chest"]:
		_joint(n, Quaternion(Vector3.UP, 0.1))
	_joint("neck", Quaternion(Vector3.UP, 0.4))
	_joint("head", Quaternion(Vector3.UP, 0.8))
	for i in 2:
		var s := SIDES[i]
		var out := -1.0 if i == 0 else 1.0
		_limb("thigh_" + s, "shin_" + s, "foot_" + s, rest["foot_" + s] + Vector3(out * 0.12, 0.05 + 0.22 * i, 0.02), Vector3(out, 0, -0.4), Vector3(0, 0, -1))
		_joint("foot_" + s, Quaternion(Vector3.UP, -out * 0.7) * Quaternion(Vector3.RIGHT, -0.5))
		_joint("clavicle_" + s, turn["chest"])
		_limb("arm_" + s, "fore_" + s, "hand_" + s, Vector3(out * (0.55 - i * 0.12), 1.15 + i * 0.5, 0.03), Vector3(out, -0.6, 0.0), Vector3(0, -0.5, 1))
		_joint("hand_" + s, turn["fore_" + s])
	gun.visible = false
	apply()
