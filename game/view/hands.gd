class_name Hands
extends Node3D
## The player's own hands with the pistol, the grenade or the wrench, seen in first person.
## A child of the camera, drawn small and close to it, so that they do not poke through walls.

enum { PISTOL = 1, GRENADE = 2 }
const SMALL := 0.35
const DRAW_S := 0.35                   # to take out the other weapon
const THROW_S := 0.7

var man: Person
var eyes := Vector3.ZERO
var held := PISTOL
var out := 0.0                         # 0 put away, 1 in the hands
var kick := 0.0
var throw_left := 0.0
var left_throw := false                # with the left hand, while the pistol stays up
var step := 0.0
var sway := Vector2.ZERO
var busy := 0.0
var flash: MeshInstance3D
var flash_left := 0.0

func _ready() -> void:
	scale = Vector3.ONE * SMALL
	man = Person.new()
	add_child(man)
	man.build(true, true)
	for m: GeometryInstance3D in find_children("*", "GeometryInstance3D", true, false):
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		m.extra_cull_margin = 2.0
	flash = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(0.16, 0.16)
	var p := StandardMaterial3D.new()
	p.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	p.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	p.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	p.albedo_texture = Effects.puff()
	p.albedo_color = Color(2.6, 1.3, 0.4)
	q.material = p
	flash.mesh = q
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flash.visible = false
	man.add_child(flash)

## Ready to shoot or throw.
func ready_up() -> bool:
	return out >= 1.0 and busy <= 0.0

func shoot() -> void:
	kick = 1.0
	flash_left = 0.05
	flash.rotation.z = randf() * TAU
	flash.scale = Vector3.ONE * randf_range(0.7, 1.2)

func throw() -> void:
	throw_left = THROW_S
	left_throw = held == PISTOL

## The muzzle in the world, for the light trail of a shot.
func muzzle() -> Vector3:
	return man.gun.global_transform * Vector3(0, 0.062, -0.17)

func follow(dt: float, weapon: int, speed: float, air: bool, working: bool, turned: Vector2) -> void:
	var goal := 1.0 if weapon == held and not working else 0.0
	if goal == 0.0 and out <= 0.0 and not working:
		held = weapon
	out = move_toward(out, goal, dt * 2.0 / DRAW_S)
	busy = move_toward(busy, 1.0 if working and out <= 0.0 else 0.0, dt * 5.0)
	kick = move_toward(kick, 0.0, dt * 6.0)
	throw_left = maxf(0.0, throw_left - dt)
	flash_left -= dt
	flash.visible = flash_left > 0.0
	step = fposmod(step + speed * dt * 0.62, 1.0)
	sway = sway.lerp((turned * 0.35).limit_length(0.05), 1.0 - exp(-dt * 12.0))
	var much := clampf(speed / DriverSim.RUN, 0.0, 1.0) * (0.0 if air else 1.0)
	var beat := Time.get_ticks_msec() * 0.0015
	var bob := Vector3(cos(step * TAU) * 0.011, -absf(sin(step * TAU)) * 0.013, 0) * much + Vector3(0, sin(beat) * 0.0018 + (0.012 if air else 0.0), 0)
	bob += Vector3(-sway.x, sway.y, 0) * 0.5
	man._start(man.rest["hips"], Quaternion.IDENTITY)
	for n: String in ["spine", "chest", "neck", "head"]:
		man._joint(n, Quaternion.IDENTITY)
	eyes = man.place["head"] + Vector3(0, 0.09, -0.06)
	man.position = -eyes
	var down := smoothstep(0.0, 1.0, 1.0 - out)
	var k := throw_left / THROW_S
	man.free_left = false
	man.gun.visible = held == PISTOL and busy <= 0.0
	man.grenade.visible = false
	man.wrench.visible = busy > 0.0
	if busy > 0.0:
		man.use_wrench(eyes + Vector3(0.04, -0.17 - (1.0 - busy) * 0.3, -0.42) + bob, Basis(Vector3.RIGHT, 0.25))
	elif held == PISTOL:
		var aim := Basis(Vector3.UP, 0.035 + sway.x) * Basis(Vector3.RIGHT, sway.y + kick * 0.20 - down * 0.9) * Basis(Vector3.BACK, -0.03)
		man.free_left = k > 0.0
		man.hold_gun(eyes + Vector3(0.080, -0.122 - down * 0.30, -0.315 + kick * 0.04) + bob, aim)
		if man.free_left:
			_fling("L", k, bob)
	elif k > 0.0:
		_fling("R", k, bob)
		_rest("L")
	else:
		var at := eyes + Vector3(0.14, -0.18 - down * 0.30, -0.30) + bob
		_nade_hand("R", at, Vector3(-0.35, 0.75, -0.7))
		_rest("L")
	flash.position = man.gun.position + man.gun.basis * Vector3(0, 0.062, -0.19)
	man.apply()

## An arm that is not in the picture.
func _rest(s: String) -> void:
	man._hand(s, eyes + Vector3(-0.2 if s == "L" else 0.2, -0.75, 0.25), Vector3.DOWN, Vector3.FORWARD, Vector3(0, 0, 1))

func _nade_hand(s: String, at: Vector3, fingers: Vector3) -> void:
	var side := -1.0 if s == "L" else 1.0
	man._hand(s, at, fingers, Vector3(-side * 0.8, 0.2, 0.5), Vector3(side * 0.8, -1, 0.3))
	man.grenade.visible = true
	man.grenade.position = at + (man.turn["hand_" + s] as Quaternion) * ((man.rest["f31_" + s] - man.rest["hand_" + s]) as Vector3) * 0.95 + Vector3(-side * 0.035, 0.01, -0.02)
	man.grenade.rotation = Vector3(0.2, 0.4, -side * 0.25)

## The grenade has left the hand at once; the arm follows through and comes back with the next one.
func _fling(s: String, k: float, bob: Vector3) -> void:
	var side := -1.0 if s == "L" else 1.0
	var t := 1.0 - k
	var at := Vector3(side * 0.17, 0.05, -0.30).lerp(Vector3(side * 0.02, -0.12, -0.60), smoothstep(0.0, 0.28, t))
	at = at.lerp(Vector3(side * 0.16, -0.55, -0.35), smoothstep(0.28, 0.65, t))
	if s == "R":
		at = at.lerp(Vector3(0.14, -0.18, -0.30), smoothstep(0.65, 1.0, t))
	if s == "R" and t > 0.6:
		_nade_hand(s, eyes + at + bob, Vector3(-0.35, 0.75, -0.7))
	else:
		man._hand(s, eyes + at + bob, Vector3(-side * 0.15, 0.7 - t * 3.0, -0.8), Vector3(-side * 0.8, 0.3, 0.3), Vector3(side, -0.6, 0.3))
