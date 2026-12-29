class_name TankPicture
extends SubViewport
## The player's own tank seen from straight above, for the status panel. It is the same model as on the
## battlefield, with its paint, equipment, turret and damage. Drawn again only when something changes.

const SIDE := 448                  # drawn at half this size, to stay sharp on dense screens
const EVERY_MS := 66
var tank: TankView
var camera: Camera3D
var shown: Array = []
var next := 0
var reach := 6.0                   # metres from the middle to the edge

func _ready() -> void:
	size = Vector2i(SIDE, SIDE)
	own_world_3d = true
	transparent_bg = true
	msaa_3d = Viewport.MSAA_4X
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.82, 0.92)
	env.ambient_light_energy = 0.45
	var air := WorldEnvironment.new()
	air.environment = env
	add_child(air)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-48), deg_to_rad(-40), 0)
	sun.light_color = Color(1, 0.95, 0.86)
	sun.light_energy = 1.0
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 40
	add_child(sun)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.position = Vector3(0, 20, 0)
	camera.rotation = Vector3(-PI / 2, 0, 0)
	camera.far = 30
	add_child(camera)
	tank = TankView.new()
	add_child(tank)

func follow(s: TankSim, gear: int) -> void:
	var now := [s.kind, gear, s.alive, roundi(rad_to_deg(s.turret)), s.part(Defs.TRACK_L), s.part(Defs.TRACK_R), s.part(Defs.GUN)]
	if now == shown or Time.get_ticks_msec() < next:
		return
	next = Time.get_ticks_msec() + EVERY_MS
	shown = now
	if tank.kind != s.kind:
		tank.build(s.kind, true)
		for p: Node3D in [tank.smoke, tank.fire, tank.dust]:
			p.visible = false
		reach = absf(s.spec.turret_z) + s.spec.turret[2] * 0.5 + s.spec.barrel[0] + 0.5
		camera.size = reach * 2.0
	tank.follow(s, {"gun_state": s.part(Defs.GUN), "track_l": s.part(Defs.TRACK_L), "track_r": s.part(Defs.TRACK_R), "engine": Defs.OK, "burning": false, "gear": gear}, 0.0, Vector3.ZERO, false)
	tank.transform = Transform3D.IDENTITY
	tank.body.rotation = Vector3.ZERO
	render_target_update_mode = SubViewport.UPDATE_ONCE
