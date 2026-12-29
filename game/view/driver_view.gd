class_name DriverView
extends Node3D
## Draws a driver on foot.

var friend := true
var man: Person
var fade := 1.0
var low := 0.0                    # 0 standing, 1 crouched
var flat := 0.0                   # 1 lying down
var step_sound := 0.0
var last := Vector3.INF
var going := Vector3.ZERO
var kick := 0.0
var throw_left := 0.0
const THROW_S := 0.55

func build(is_friend: bool) -> void:
	friend = is_friend
	man = Person.new()
	add_child(man)
	man.build(friend)

## The player looks out of this body: keep its shadow, but do not draw it.
func only_shadow(on: bool) -> void:
	var how := GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if on else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	if man.body.cast_shadow != how:
		for n: GeometryInstance3D in find_children("*", "GeometryInstance3D", true, false):
			n.cast_shadow = how

func shoot() -> void:
	kick = 1.0

func throw() -> void:
	throw_left = THROW_S

## Returns true when a foot comes down loudly enough to hear.
func follow(d: DriverSim, working: bool, dt: float, lift: float, offset := Vector3.ZERO) -> bool:
	var at := d.pos + offset
	var speed := Vector3.ZERO if last == Vector3.INF else (at - last) / maxf(dt, 0.001)
	speed.y = 0.0
	last = at
	going = going.lerp(speed.limit_length(7.0), 1.0 - exp(-dt * 14.0))
	kick = move_toward(kick, 0.0, dt * 7.0)
	throw_left = maxf(0.0, throw_left - dt)
	low = move_toward(low, 1.0 if d.stance == DriverSim.CROUCH or working else 0.0, dt * 6.0)
	flat = move_toward(flat, 1.0 if d.stance == DriverSim.PRONE else 0.0, dt * 3.0)
	var smooth_flat := smoothstep(0.0, 1.0, flat)
	position = at + Vector3.UP * 0.13 * smooth_flat
	rotation = Vector3(0, d.yaw, 0)
	man.rotation.x = -smooth_flat * PI * 0.5
	man.pose(going.rotated(Vector3.UP, -d.yaw), low * (1.0 - smooth_flat), smooth_flat, lift, clampf(d.pitch, -1.2, 1.2), kick, throw_left / THROW_S, working, dt)
	step_sound += going.length() * dt if lift < 0.05 else 0.0
	if step_sound > 1.7:
		step_sound = 0.0
		return going.length() > 3.0            # walking and crawling make no noise
	return false

## Lying dead on the ground.
func fall(at: Vector3, yaw: float) -> void:
	position = at + Vector3.UP * 0.12
	rotation = Vector3(0, yaw, 0)
	man.rotation = Vector3(PI * 0.5, 0, 0)
	man.limp()

func set_fade(f: float) -> void:
	fade = f
	for n in find_children("*", "GeometryInstance3D", true, false):
		n.transparency = 1.0 - f
