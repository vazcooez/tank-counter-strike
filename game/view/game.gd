extends Node
## The playable client: menu, battlefield view, camera and controls.

var options: Dictionary
var menu: Menu
var hud: Hud
var client: GameClient
var holder: Node
var world: Node3D
var ground: TerrainView
var fx: Effects
var sight_map: SightMap
var team_sight: TeamSight
var camera: Camera3D
var views: Dictionary = {}          # tank id -> TankView
var people: Dictionary = {}         # driver id -> DriverView
var engines: Dictionary = {}        # tank id -> looping engine sound
var printed: Dictionary = {}        # tank id -> where it last left a track print
var mg_next: Dictionary = {}        # tank id -> time of its next tracer
var server_pid := -1
var bots_pid := -1
var bots_wait: Array = []           # how to start the practice players, until they are started
var settings := ConfigFile.new()
const SETTINGS := "user://settings.cfg"

var cam_yaw := 0.0
var cam_pitch := deg_to_rad(48)
var cam_dist := 48.0
var cam_goal := 48.0
var cam_focus := Vector3.ZERO
var lean := Vector3.ZERO
var aim_point := Vector3.ZERO
var chosen_shell := Defs.AP
var look_pitch := 0.0                 # first person: how far up the player looks; cam_yaw is the direction
var look_kick := Vector2.ZERO         # the pistol throws the view up a little, and it comes back
var turned := Vector2.ZERO            # mouse movement since the last picture
var eye_high := 1.6
var on_foot := false
var weapon := Hands.PISTOL
var prone := false
var taps := {}                        # keys just pressed: a very short press must count too, see _pressed
var hands: Hands
var death := {}                       # how the player died, shown for DEATH_S
var death_left := 0.0
const DEATH_S := 5.0
var under_mark := 0                   # person under the crosshair
var own_steps := Vector3.INF
var shake := 0.0
var bot: Bot
var was_loaded := true
var sighting := false
var sight_dir := Vector3.FORWARD      # where the player wants the gun to point; the turret follows it
var zoom := 1                         # chosen with the wheel in the turret view
var zoom_now := 1.0                   # the same, gliding
var sight_basis := Basis.IDENTITY     # the view: always straight along the turret
var tool_sound := 0.0
var eased := 0                      # how many steps the graphics were lowered to keep the game smooth
var slow := 0.0
var settled := 0.0
var sides_for := -1                 # round whose camera direction has been set

func _ready() -> void:
	settings.load(SETTINGS)
	if settings.get_value("player", "key", "") == "":
		settings.set_value("player", "key", Crypto.new().generate_random_bytes(16).hex_encode())
		settings.save(SETTINGS)
	Keys.open(settings)
	menu = Menu.new()
	menu.settings = settings
	add_child(menu)
	menu.join.connect(_join)
	menu.host.connect(_host)
	if options.has("name"):
		menu.choice.name = options.name
	if options.has("team"):
		menu.choice.team = maxi(0, ["red", "blue", "watch"].find(options.team))
	if options.has("tank"):
		menu.choice.tank = maxi(0, Defs.TANK_IDS.find(options.tank))
	if options.has("connect"):
		_join(options.connect, options.get("password", ""))
	elif options.has("host"):
		_host(options.host, int(options.get("fill", 0)))
	if options.has("shots"):
		_take_shots()

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		_stop_server()

func _stop_server() -> void:
	bots_wait = []
	for pid in [server_pid, bots_pid]:
		if pid > 0:
			OS.kill(pid)
	server_pid = -1
	bots_pid = -1

func _run(args: Array) -> int:
	var all := ["--headless"]
	if OS.has_feature("editor"):
		all += ["--path", ProjectSettings.globalize_path("res://")]
	return OS.create_process(OS.get_executable_path(), all + ["--"] + args)

func _host(map: String, fill: int) -> void:
	_stop_server()
	var secret := Crypto.new().generate_random_bytes(12).hex_encode()
	var args := ["--server", "--hosted", "--map", map, "--maps", map, "--name", menu.choice.name + "'s server", "--admin_password", secret]
	for k: String in menu.host_settings():
		args += ["--" + k, str(menu.host_settings()[k])]
	for k: String in options:
		if (ServerConfig.ABOUT.has(k) and k != "name") or k == "round_seconds":
			args += ["--" + k, options[k]]
	server_pid = _run(args)
	if server_pid <= 0:
		menu.say("Could not start the server.")
		return
	menu.say("Starting the server...")
	await get_tree().create_timer(2.0).timeout
	if server_pid <= 0 or not OS.is_process_running(server_pid):
		server_pid = -1
		menu.say("Could not start the server. Another one may already be running on this PC: join 127.0.0.1, or close it first.")
		return
	var word: String = menu.host_settings().get("password", "")
	var port: String = options.get("port", str(Defs.PORT))
	if fill > 0:                      # they start once this player is in, see _enter
		bots_wait = ["--practice", "--bots", str(fill), "--map", map, "--first", str(1 - choice_team()), "--connect", "127.0.0.1:" + port] + (["--password", word] if word else [])
	_join("127.0.0.1:" + port, word)
	client.set_meta("login", secret)

func choice_team() -> int:
	return menu.choice.team % 2

func _join(address: String, password := "") -> void:
	if client:
		return
	var to: Array = load("res://main.gd").parse_address(address)
	holder = Node.new()
	holder.name = "Session"
	get_parent().add_child(holder)
	client = GameClient.new()
	client.player_name = menu.choice.name
	client.want_team = menu.choice.team
	client.want_kind = menu.choice.tank
	client.key = settings.get_value("player", "key", "") if not options.has("name") else ""
	client.password = password
	client.set_meta("address", address)
	client.joined.connect(_enter)
	client.ended.connect(_leave)
	client.happened.connect(_on_event)
	holder.add_child(client)
	menu.say("Connecting to %s..." % address)
	var err := client.start(load("res://main.gd").make_net(holder), to[0], to[1])
	if err != OK:
		_leave("Could not connect: %s" % error_string(err))

func _leave(why: String) -> void:
	# called from inside a network signal, so take things apart on the next frame
	(func() -> void:
		if client:
			client.stop()
		if holder:
			get_tree().set_multiplayer(null, holder.get_path())
			holder.queue_free()
		_clear_world()
		client = null
		holder = null
		bot = null
		_stop_server()
		menu.visible = true
		menu.say(why)).call_deferred()

func _clear_world() -> void:
	sighting = false
	for n: Node in [world, hud]:
		if n:
			n.queue_free()
	world = null
	hud = null
	hands = null
	on_foot = false
	death = {}
	death_left = 0.0
	views.clear()
	people.clear()
	engines.clear()
	printed.clear()
	mg_next.clear()
	cam_focus = Vector3.ZERO
	sides_for = -1

func _enter() -> void:
	_clear_world()                 # also on a change of map
	menu.visible = false
	menu.remember(client.get_meta("address"), client.server_name)
	world = Node3D.new()
	add_child(world)
	_sky()
	ground = TerrainView.new()
	world.add_child(ground)
	ground.build(client.terrain)
	sight_map = SightMap.new()
	sight_map.terrain = client.terrain
	world.add_child(sight_map)
	team_sight = TeamSight.new()
	team_sight.terrain = client.terrain
	world.add_child(team_sight)
	fx = Effects.new()
	world.add_child(fx)
	fx.make_sounds()
	TankView.prepare()
	camera = Camera3D.new()
	camera.near = 0.3
	camera.far = 2600
	world.add_child(camera)
	camera.make_current()
	hands = Hands.new()
	hands.visible = false
	camera.add_child(hands)
	_weather()
	hud = Hud.new()
	hud.game = self
	add_child(hud)
	if client.has_meta("login"):
		client.ask("chat", {"text": "/login " + client.get_meta("login")})
		client.remove_meta("login")
	if bots_wait:
		bots_pid = _run(bots_wait)
		bots_wait = []
	if options.has("autoplay") and bot == null:
		bot = Bot.new()
		bot.client = client
		holder.add_child(bot)

func _weather() -> void:
	var kind: String = {"frozen_lake": "snow", "mountain_pass": "snow", "marshland": "rain"}.get(client.terrain.slug, "")
	if kind == "" or settings.get_value("video", "quality", 1) == 0:
		return
	var p := CPUParticles3D.new()
	var q := QuadMesh.new()
	var snow := kind == "snow"
	q.size = Vector2(0.11, 0.11) if snow else Vector2(0.02, 0.9)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(1, 1, 1, 0.85) if snow else Color(0.75, 0.8, 0.85, 0.28)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES if snow else BaseMaterial3D.BILLBOARD_FIXED_Y
	if snow:
		m.albedo_texture = Effects.puff()
	q.material = m
	p.mesh = q
	p.amount = 700
	p.lifetime = 5.0 if snow else 1.1
	p.preprocess = p.lifetime
	p.local_coords = false
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(45, 12, 45)
	p.direction = Vector3(0.25, -1, 0.1)
	p.spread = 12 if snow else 1
	p.initial_velocity_min = 3 if snow else 26
	p.initial_velocity_max = 5 if snow else 32
	p.gravity = Vector3.ZERO
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.name = "Weather"
	world.add_child(p)

func _sky() -> void:
	var slug := client.terrain.slug
	var cold := slug in ["frozen_lake", "mountain_pass"]
	var hot := slug in ["desert_dunes", "quarry"]
	var wet := slug in ["marshland", "ruined_town"]
	var env := Environment.new()
	settled = -6.0                    # loading a map is always slow; do not judge by it
	var sky := Sky.new()
	var pm := ProceduralSkyMaterial.new()
	pm.sky_top_color = Color(0.36, 0.42, 0.50) if cold or wet else Color(0.25, 0.42, 0.66)
	pm.sky_horizon_color = Color(0.72, 0.75, 0.78) if cold or wet else (Color(0.86, 0.78, 0.65) if hot else Color(0.74, 0.76, 0.74))
	pm.ground_horizon_color = pm.sky_horizon_color
	pm.ground_bottom_color = Color(0.25, 0.23, 0.2)
	sky.sky_material = pm
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.6
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0 if slug != "frozen_lake" else 0.75
	env.fog_enabled = true
	env.fog_light_color = pm.sky_horizon_color
	env.fog_density = 0.0011 if wet else 0.0005
	env.fog_sky_affect = 0.2
	env.glow_enabled = true
	env.glow_intensity = 0.5
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.05
	env.adjustment_saturation = 0.95
	var quality: int = settings.get_value("video", "quality", 1)
	env.ssao_enabled = quality >= 1
	env.ssao_radius = 1.5
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-42 if not hot else -55), deg_to_rad(35), 0)
	sun.light_color = Color(1, 0.94, 0.84) if not cold else Color(0.95, 0.96, 1)
	sun.light_energy = 0.75 if wet else 1.1
	sun.shadow_enabled = true
	shadow_far = [140, 260, 420][quality]
	sun.directional_shadow_max_distance = shadow_far
	sunlight = sun
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL if quality == 0 else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.shadow_blur = 1.2
	world.add_child(sun)
	var port := world.get_viewport()
	port.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][quality]
	port.scaling_3d_scale = [0.75, 1.0, 1.0][quality]
	air = env
	for k in eased:
		_ease(k + 1)

var air: Environment
var sunlight: DirectionalLight3D
var shadow_far := 260.0
## On foot the eye is near the ground: short shadows look sharper there and cost less.
func _shadow_reach() -> void:
	sunlight.directional_shadow_max_distance = minf(shadow_far, 80.0) if on_foot else shadow_far

const EASE_STEPS := 4
## A PC that cannot keep up gets simpler graphics, one step at a time, instead of a stuck game.
func _ease(step: int) -> void:
	var port := world.get_viewport()
	var sun: DirectionalLight3D = world.find_children("*", "DirectionalLight3D", false, false)[0]
	match step:
		1:
			air.ssao_enabled = false
			port.msaa_3d = Viewport.MSAA_DISABLED
		2:
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
			shadow_far = minf(shadow_far, 120)
			_shadow_reach()
			air.glow_enabled = false
		3:
			port.scaling_3d_scale = minf(port.scaling_3d_scale, 0.67)
		4:
			sun.shadow_enabled = false
			port.scaling_3d_scale = 0.5

func _watch_speed(dt: float) -> void:
	settled += dt
	if settled < 0.0 or eased >= EASE_STEPS or not get_window().has_focus() or options.has("shots"):
		slow = 0.0
		return
	slow = maxf(0.0, slow + (dt if dt > 1.0 / 30.0 else -dt * 2.0))
	if slow > 3.0:
		slow = 0.0
		settled = -2.0
		eased += 1
		_ease(eased)
		if eased == 1:
			hud.say("Graphics made simpler to keep the game smooth")

## Just died: the view stays there and tells why.
func seeing_death() -> bool:
	return death_left > 0.0 and not client.living and death.out

## Our own view is ready to draw.
func watching() -> bool:
	return client != null and hud != null and client.ready_to_show

func _input(e: InputEvent) -> void:
	if not watching() or not e is InputEventMouseMotion or hud.modal():
		return
	var speed: float = settings.get_value("mouse", "speed", 1.0)
	if sighting:
		_steer_sight(-e.relative.x * 0.0020 * speed / zoom_now, -e.relative.y * 0.0020 * speed / zoom_now)
	elif first() and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var by: Vector2 = -e.relative * 0.0022 * speed
		cam_yaw = wrapf(cam_yaw + by.x, -PI, PI)
		look_pitch = clampf(look_pitch + by.y, -1.5, 1.5)
		turned += by

## The player is on foot and sees through the crewman's eyes.
func first() -> bool:
	return client.living and not client.rig.inside

func _unhandled_input(e: InputEvent) -> void:
	if not watching():
		return
	if e is InputEventMouseButton and e.pressed:
		var step := -1 if e.button_index == MOUSE_BUTTON_WHEEL_UP else (1 if e.button_index == MOUSE_BUTTON_WHEEL_DOWN else 0)
		if sighting:
			zoom = clampi(zoom - step, 1, most_zoom())
		elif first():
			if step:
				weapon = Hands.PISTOL + Hands.GRENADE - weapon
		else:
			cam_goal = clampf(cam_goal * pow(1.15, step), 14.0, 130.0)
	if e is InputEventMouseMotion and not first() and Keys.down("turn"):
		cam_yaw -= e.relative.x * 0.005
		cam_pitch = clampf(cam_pitch + e.relative.y * 0.004, deg_to_rad(18), deg_to_rad(80))
	if not (e is InputEventMouseButton or e is InputEventKey) or not e.pressed:
		return
	if e is InputEventKey and e.physical_keycode == KEY_ESCAPE:
		hud.escape()
		return
	var code := Keys.code(e)
	if code == 0:
		return
	var o := Keys.on
	for a: String in ["fire", "smoke", "douse", "shoot", "throw", "jump"]:
		if code == o[a]:
			taps[a] = -1
	if code == o.chat or code == o.team_chat:
		hud.open_chat(code == o.team_chat)
	elif code == o.shop:
		hud.toggle_shop()
	elif code == o.help:
		hud.show_keys(not hud.keys_shown())
	elif code == o.tips:
		hud.toggle_help()
	elif not client.living:
		if death_left <= 0.0 and (code == o.fire or code == o.sight):
			client.ask("watch", {"step": 1 if code == o.fire else -1})
	elif client.rig.inside:
		if code == o.shell1:
			chosen_shell = Defs.AP
		elif code == o.shell2:
			chosen_shell = Defs.HE
		elif code == o.shell3:
			chosen_shell = Defs.TUNGSTEN
		elif code == o.sight:
			_set_sighting(not sighting)
	elif code == o.weapon1:
		weapon = Hands.PISTOL
	elif code == o.weapon2:
		weapon = Hands.GRENADE
	elif code == o.prone:
		prone = not prone
	elif code == o.crouch or code == o.jump:
		prone = false

func _set_sighting(on: bool) -> void:
	if on == sighting:
		return
	sighting = on
	if on:
		zoom = 1
		zoom_now = 1.0
		sight_basis = _turret_basis()
		sight_dir = -sight_basis.z

## How far the sight of this type of tank magnifies.
func most_zoom() -> int:
	return int(client.me.spec.get("zoom", 1))

func _turret_basis() -> Basis:
	return client.me.basis * Basis(Vector3.UP, client.me.turret)

## The eyes of the commander, who stands in the hatch on top of the turret.
func _crew_eye() -> Vector3:
	var me := client.me
	var t: Array = me.spec.turret
	return me.pos + me.basis * (me.turret_pivot() + Basis(Vector3.UP, me.turret) * Vector3(-t[0] * 0.18, t[1] * 0.5 + 1.45, t[2] * 0.12))

## Move the aim mark. It cannot leave the view, so far turns wait for the turret.
func _steer_sight(yaw: float, pitch: float) -> void:
	var d := sight_basis.transposed() * sight_dir
	yaw = clampf(atan2(-d.x, -d.z) + yaw, -0.5 / zoom_now, 0.5 / zoom_now)
	pitch = clampf(asin(clampf(d.y, -1.0, 1.0)) + pitch, -0.36 / zoom_now, 0.36 / zoom_now)
	sight_dir = sight_basis * (Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch) * Vector3.FORWARD)

func _process(dt: float) -> void:
	if not watching() or client.terrain == null:
		return
	_watch_speed(dt)
	var me := client.me
	var rig := client.rig
	if client.living and client.round_info.phase <= Defs.BUY and sides_for != client.round_info.number:
		sides_for = client.round_info.number       # look at the enemy's side when a round begins
		cam_yaw = me.yaw
		cam_focus = me.pos
	death_left = maxf(0.0, death_left - dt)
	if client.living and death.get("out", false) and death_left < DEATH_S - 1.0:
		death_left = 0.0                   # back in the fight
	if first() != on_foot:
		on_foot = first()
		taps.clear()
		hands.visible = on_foot
		_shadow_reach()
		if on_foot:                        # look where the turret looked
			var way := -_turret_basis().z
			cam_yaw = atan2(-way.x, -way.z)
			look_pitch = 0.0
			look_kick = Vector2.ZERO
			prone = false
			weapon = Hands.PISTOL
			hands.out = 0.0
			own_steps = Vector3.INF
			eye_high = 1.9
	if sighting and (not client.living or not rig.inside or hud.modal()):
		_set_sighting(false)
	# between two simulation steps, slide along with the tank's speed
	var part := Engine.get_physics_interpolation_fraction() * Defs.TICK
	var ahead := Vector3.ZERO
	if client.living and rig.inside:
		ahead = -me.basis.z * me.speed() * part
	elif client.living:
		ahead = -client.foot_step * (1.0 - Engine.get_physics_interpolation_fraction())
	var shown := client.error + ahead if client.living else Vector3.ZERO
	var at := cam_focus
	var sight := 0.0
	var eyes := cam_focus
	if client.living:
		at = rig.at() + shown
		sight = rig.sight()
	elif seeing_death():                   # stay with the wreck or the body
		at = death.pos
		sight = Defs.FOOT_SIGHT * Defs.sight_scale
	elif client.walkers.has(client.watch):
		at = client.walkers[client.watch].man.pos
		sight = Defs.FOOT_SIGHT * Defs.sight_scale
		if client.remotes.has(client.watch) and client.remotes[client.watch].state.get("gear", 0) >> Defs.GEAR.find("binoculars") & 1:
			sight *= 1.6
	elif client.remotes.has(client.watch):
		at = client.remotes[client.watch].sim.pos
		sight = client.remotes[client.watch].sim.sight() if client.remotes[client.watch].sim.hp.size() else client.remotes[client.watch].sim.spec.sight_m
	elif cam_focus == Vector3.ZERO:
		var m := client.terrain.size * 0.5
		at = Vector3(m, client.terrain.height(m, m), m)
	if cam_focus == Vector3.ZERO or client.living or cam_focus.distance_to(at) > 60.0:
		cam_focus = at
	else:
		cam_focus = cam_focus.lerp(at, minf(1.0, dt * 8))
	eyes = cam_focus
	_camera(dt, cam_focus)
	_aim()
	if bot == null:
		_command()
	if client.living and rig.inside and me.shells[chosen_shell] == 0:
		chosen_shell = me.shell_type
	_draw_tanks(dt, shown)
	_draw_people(dt, shown)
	fx.step_grenades(dt, client.terrain, client._others())
	sight_map.follow(rig.eye() if client.living else eyes + Vector3.UP * 2.6, sight, dt)
	team_sight.follow(_team_eyes() if sight > 0.0 else {}, dt)
	fx.listener = camera.global_position if not sighting else eyes
	if on_foot:
		_follow_hands(dt)
	fx.focus = rig.at() + Vector3.UP * 1.5 if client.living else Vector3.INF
	var weather := world.get_node_or_null("Weather")
	if weather:
		weather.global_position = camera.global_position.lerp(eyes, 0.5) + Vector3.UP * 14
	var loaded := me.reload <= 0.0
	if loaded and not was_loaded and client.living and rig.inside:
		fx.play_flat("reload", -4)
	was_loaded = loaded
	tool_sound -= dt
	if client.work and tool_sound <= 0.0:
		tool_sound = randf_range(0.45, 0.8)
		fx.play("wrench", rig.at(), -2)

## id -> [eye, range] of every living teammate, on foot or in a tank.
func _team_eyes() -> Dictionary:
	var eyes := {}
	var team := client.view_team()
	for r: GameClient.Remote in client.remotes.values():
		if r.sim.team == team and r.sim.alive and r.state.get("manned", false) and r.id != client.my_id:
			eyes[r.id] = [r.sim.eye(), r.sim.spec.sight_m * Defs.sight_scale]      # better or broken optics of others are not known here
	for w: GameClient.Walker in client.walkers.values():
		if client.roster.get(w.id, {}).get("team", -1) == team and w.id != client.my_id:
			eyes[w.id] = [w.man.eye(), w.man.sight()]
	return eyes

## Held down, or pressed so briefly that no step of the battle has seen it yet.
func _pressed(action: String) -> bool:
	if taps.has(action):
		if taps[action] < 0:
			taps[action] = client.seq
		if client.seq == taps[action]:
			return true
		taps.erase(action)
	return Keys.down(action)

func _command() -> void:
	var c := Wire.blank_input()
	c.aim = aim_point
	c.shell = chosen_shell
	if hud.typing() or hud.paused:
		client.command = c
		return
	var x := float(Keys.down("right")) - float(Keys.down("left"))
	var y := float(Keys.down("forward")) - float(Keys.down("back"))
	c.use = Keys.down("use")
	if client.rig.inside:
		c.throttle = y
		c.steer = x
		if not hud.modal():
			c.fire = _pressed("fire")
			c.mg = Keys.down("mg")
		c.douse = _pressed("douse")
		c.smoke = _pressed("smoke")
	else:
		# on foot the keys follow the camera
		var way := (Basis(Vector3.UP, cam_yaw) * Vector3(x, 0, -y)).limit_length(1.0)
		c.throttle = -way.z
		c.steer = way.x
		if not hud.modal():
			var now := _pressed("shoot") and hands.ready_up() and hands.held == weapon
			c.fire = now and weapon == Hands.PISTOL
			c.smoke = _pressed("throw") or now and weapon == Hands.GRENADE
		c.repair = Keys.down("repair")
		c.walk = Keys.down("walk")
		c.jump = _pressed("jump")
		c.stance = DriverSim.PRONE if prone else (DriverSim.CROUCH if Keys.down("crouch") else DriverSim.STAND)
	client.command = c

func _draw_tanks(dt: float, shown: Vector3) -> void:
	var me := client.me
	if client.living and me.present:
		_show(me, {"gun_state": me.part(Defs.GUN), "track_l": me.part(Defs.TRACK_L), "track_r": me.part(Defs.TRACK_R), "engine": me.part(Defs.ENGINE), "burning": me.fire_time >= 0.0, "leak": me.part(Defs.FUEL) != Defs.OK, "manned": client.rig.inside, "mg": false, "gear": me.gear() | (Defs.GEAR_SMOKE if client.own.smoke > 0 else 0)}, dt, shown if client.rig.inside else Vector3.ZERO)
	for r: GameClient.Remote in client.remotes.values():
		if not r.state.is_empty() and not (client.living and r.id == client.my_id):
			_show(r.sim, r.state, dt, Vector3.ZERO)
			views[r.id].visible = true
	for id: int in views.keys():
		if id == client.my_id and client.living:
			continue
		var v: TankView = views[id]
		if not client.remotes.has(id):         # out of sight: fade away
			v.set_fade(v.fade - dt)
			if v.fade <= 0.02:
				v.queue_free()
				views.erase(id)
				engines.erase(id)
				printed.erase(id)
		else:
			v.set_fade(minf(1.0, v.fade + dt * 4.0))

func _show(s: TankSim, state: Dictionary, dt: float, offset: Vector3) -> void:
	var friend := s.team == client.view_team()
	var v: TankView = views.get(s.id)
	if v == null:
		v = TankView.new()
		world.add_child(v)
		views[s.id] = v
		v.build(s.kind, friend)
		if s.id != client.my_id:
			v.set_fade(0.05)
		var e := AudioStreamPlayer3D.new()
		e.stream = fx.sounds.engine
		e.unit_size = 16
		e.max_distance = 420
		e.volume_db = -8
		v.add_child(e)
		e.play(randf())
		engines[s.id] = e
	elif v.kind != s.kind or v.friend != friend:
		var keep := engines[s.id] as AudioStreamPlayer3D
		v.remove_child(keep)
		v.build(s.kind, friend)
		v.add_child(keep)
		keep.play()
	v.follow(s, state, dt, offset, camera.global_position.distance_to(s.pos) < 350.0)
	var e: AudioStreamPlayer3D = engines[s.id]
	var quiet: bool = not s.alive or state.engine == Defs.BROKEN or not state.get("manned", true) or v.position.distance_to(fx.listener) > 400.0
	if e.stream_paused != quiet:
		e.stream_paused = quiet
	e.pitch_scale = lerpf(e.pitch_scale, [1.15, 0.95, 0.75, 0.9][s.kind] * (0.8 + absf(s.speed()) * 0.05), minf(1, dt * 4))
	if s.alive and absf(s.speed()) > 0.4:
		var from: Vector3 = printed.get(s.id, Vector3.INF)
		if from.distance_to(s.pos) > 0.42:
			printed[s.id] = s.pos
			if not client.terrain.ground_at(s.pos.x, s.pos.z) in [Defs.ROCK, Defs.ICE, Defs.SHALLOW]:
				fx.track_print(s, from.distance_to(s.pos) if from.distance_to(s.pos) < 3.0 else 0.42)
			ground.crush(s)
	if state.get("mg", false) and Time.get_ticks_msec() > mg_next.get(s.id, 0):
		mg_next[s.id] = Time.get_ticks_msec() + 100
		_mg_tracer(s)

func _mg_tracer(s: TankSim) -> void:
	var from := s.pos + s.basis * (s.turret_pivot() + Basis(Vector3.UP, s.turret) * Vector3(s.spec.turret[0] * 0.25, 0, -s.spec.turret[2] * 0.5 - 0.5))
	var dir := s.gun_dir()
	var hit := client.terrain.raycast(from, from + dir * Defs.MG_RANGE)
	fx.mg(from, dir, from.distance_to(hit) if hit != Vector3.INF else Defs.MG_RANGE)

func _draw_people(dt: float, shown: Vector3) -> void:
	var seen := {}
	if client.living and not client.rig.inside:
		_show_man(client.my_id, client.rig.driver, not client.work.is_empty(), dt, shown, client.my_team())
		seen[client.my_id] = true
	for w: GameClient.Walker in client.walkers.values():
		if not seen.has(w.id):
			_show_man(w.id, w.man, w.working, dt, Vector3.ZERO, client.roster.get(w.id, {}).get("team", 0))
			seen[w.id] = true
	for id: int in people.keys():
		if not seen.has(id):
			var v: DriverView = people[id]
			v.set_fade(v.fade - dt * 2.0)
			if v.fade <= 0.05:
				v.queue_free()
				people.erase(id)

func _show_man(id: int, man: DriverSim, working: bool, dt: float, offset: Vector3, team: int) -> void:
	var v: DriverView = people.get(id)
	if v == null:
		v = DriverView.new()
		world.add_child(v)
		v.build(team == client.view_team())
		people[id] = v
	elif v.fade < 1.0:
		v.set_fade(minf(1.0, v.fade + dt * 4))
	if id == client.my_id:
		v.only_shadow(on_foot)
	if v.follow(man, working, dt, maxf(0.0, man.pos.y - client.terrain.height(man.pos.x, man.pos.z)), offset):
		fx.play("step", man.pos, -10 if id != client.my_id else -16)

func _follow_hands(dt: float) -> void:
	var man := client.rig.driver
	var air := absf(man.vel.y) > 0.5
	hands.follow(dt, weapon, Vector2(man.vel.x, man.vel.z).length(), air, not client.work.is_empty(), turned)
	turned = Vector2.ZERO
	look_kick = look_kick.lerp(Vector2.ZERO, 1.0 - exp(-dt * 9.0))
	if own_steps != Vector3.INF and own_steps.y < -3.0 and not air:
		fx.play("step", man.pos, -8)         # landing after a jump
	own_steps = man.vel

## The direction the player looks on foot.
func look() -> Basis:
	return Basis(Vector3.UP, cam_yaw + look_kick.x) * Basis(Vector3.RIGHT, clampf(look_pitch + look_kick.y, -1.55, 1.55))

func _camera(dt: float, target: Vector3) -> void:
	shake = move_toward(shake, 0.0, dt * 2.5)
	var jolt := Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * shake * shake
	camera.near = 0.3
	if sighting:
		sight_basis = sight_basis.slerp(_turret_basis(), 1.0 - exp(-dt * 18.0)).orthonormalized()
		zoom = mini(zoom, most_zoom())
		zoom_now = lerpf(zoom_now, zoom, 1.0 - exp(-dt * 14.0))
		_steer_sight(0.0, 0.0)
		camera.fov = rad_to_deg(2.0 * atan(tan(deg_to_rad(27.5)) / zoom_now))
		camera.global_transform = Transform3D(sight_basis, _crew_eye() + target - client.rig.at() + jolt * 0.12 / zoom_now)
		return
	if first():
		var man := client.rig.driver
		eye_high = lerpf(eye_high, DriverSim.TALL[man.stance] * 0.92, 1.0 - exp(-dt * 14.0))
		var bob := sin(hands.step * TAU * 2.0) * 0.014 * clampf(Vector2(man.vel.x, man.vel.z).length() / DriverSim.RUN, 0.0, 1.0) if absf(man.vel.y) < 0.5 else 0.0
		camera.fov = 72
		camera.near = 0.05
		camera.global_transform = Transform3D(look(), target + Vector3.UP * (eye_high + bob) + jolt * 0.05)
		return
	camera.fov = 45
	if seeing_death():                    # near, low, and slowly around it
		cam_yaw += dt * 0.12
		var near := 20.0 if death.tank else 8.0
		var from := target + Vector3.UP + Basis(Vector3.UP, cam_yaw) * Basis(Vector3.RIGHT, -0.42) * Vector3(0, 0, near)
		from.y = maxf(from.y, client.terrain.height(from.x, from.z) + 1.5)
		camera.look_at_from_position(from + jolt * 0.5, target + Vector3.UP)
		return
	cam_dist = lerpf(cam_dist, cam_goal, minf(1.0, dt * 6))
	if not hud.typing():
		cam_yaw += (float(Keys.down("turn_left")) - float(Keys.down("turn_right"))) * dt * 1.6
	# lean toward the pointer, to look ahead of the tank
	var size := get_viewport().get_visible_rect().size
	var m := (get_viewport().get_mouse_position() / size * 2.0 - Vector2.ONE).clamp(-Vector2.ONE, Vector2.ONE)
	if bot or Keys.down("turn") or hud.modal() or not client.living:
		m = Vector2.ZERO
	lean = lean.lerp(Basis(Vector3.UP, cam_yaw) * Vector3(m.x, 0, m.y) * cam_dist * 0.42, minf(1.0, dt * 4))
	var look := target + lean
	look.y = lerpf(target.y, client.terrain.height(look.x, look.z), 0.6) + 1.5
	var at := look + Basis(Vector3.UP, cam_yaw) * Basis(Vector3.RIGHT, -cam_pitch) * Vector3(0, 0, cam_dist)
	at.y = maxf(at.y, client.terrain.height(at.x, at.z) + 3.0)
	camera.look_at_from_position(at + jolt * 0.8, look)

## Where the aim marker is on the screen.
func aim_mark() -> Vector2:
	if first():
		return get_viewport().get_visible_rect().size * 0.5
	return camera.unproject_position(camera.global_position + sight_dir * 1000.0) if sighting else get_viewport().get_mouse_position()

func _aim() -> void:
	under_mark = 0
	if first():
		var eye := client.rig.driver.eye()
		var way := -look().z
		aim_point = eye + way * 1000.0
		var wall := client.terrain.raycast(eye, eye + way * 120.0)
		var near := eye.distance_to(wall) if wall != Vector3.INF else 120.0
		for w: GameClient.Walker in client.walkers.values():
			var met := DriverSim.meets(eye, way, near, w.man.pos, w.man.yaw, w.man.stance)
			if met:
				near = met[0]
				under_mark = w.id
		return
	var mark := aim_mark()
	var from := camera.project_ray_origin(mark)
	var dir := camera.project_ray_normal(mark)
	var far := 1500.0 if sighting else 900.0
	var hit := client.terrain.raycast(from, from + dir * far)
	var dist := from.distance_to(hit) if hit != Vector3.INF else far
	for r: GameClient.Remote in client.remotes.values():
		if r.sim.present and not r.sim.spec.is_empty():
			dist = minf(dist, Ballistics.reach(r.sim, from, dir, dist))
	for w: GameClient.Walker in client.walkers.values():
		var m := w.man.middle() - from
		var along := m.dot(dir)
		if along > 0.0 and along < dist + 2.0 and (m - dir * along).length() < 0.8:
			aim_point = w.man.middle()
			return
	aim_point = from + dir * dist

func _on_event(kind: String, d: Dictionary) -> void:
	if fx == null or hud == null or world == null:
		return
	var me := client.me
	match kind:
		"my_shot":
			fx.muzzle(me.muzzle(), me.gun_dir())
			shake = 0.8
			if views.has(me.id):
				views[me.id].kick()
		"my_mg":
			_mg_tracer(me)
		"shot":
			fx.shell(d.id, d.pos, d.vel)
			if d.by != client.my_id:
				fx.muzzle(d.pos, d.vel.normalized())
				if views.has(d.by):
					views[d.by].kick()
		"boom":
			fx.play("shot", d.pos, -2)
			hud.heard(d.pos)
		"impact":
			fx.impact(d)
			if client.living and d.pos.distance_to(client.rig.at()) < 12.0:
				shake = maxf(shake, 0.9)
			hud.hit(d)
		"smoke":
			fx.smoke_cloud(d.pos)
		"intel":
			for n: Vector2 in d.noises:
				fx.play("rumble", Vector3(n.x, client.terrain.height(n.x, n.y), n.y), -4)
			hud.intel(d)
		"lost":
			if d.seen:
				var at := Vector3.INF
				if d.id == client.my_id:
					at = me.pos
				elif client.remotes.has(d.id):
					at = client.remotes[d.id].sim.pos
				if at != Vector3.INF:
					fx.explosion(at + Vector3.UP, 1.4)
			hud.lost(d)
		"death":
			death = d
			death_left = DEATH_S
		"killed":
			if d.pos != Vector3.INF:
				var v := DriverView.new()
				world.add_child(v)
				v.build(client.roster.get(d.id, {}).get("team", 0) == client.view_team())
				v.fall(d.pos, randf() * TAU)
				v.add_to_group("fallen")
			if people.has(d.id):
				people[d.id].queue_free()
				people.erase(d.id)
			hud.killed(d)
		"round":
			if d.phase == Defs.BUY:
				chosen_shell = Defs.AP
				get_tree().call_group("fallen", "queue_free")
			if d.phase == Defs.ROUND:
				fx.play_flat("horn", -6)
			hud.round_changed(d)
		"fixed":
			fx.play_flat("reload", -2)
			hud.say("%s repaired" % Defs.PART_NAMES[d.part])
		"pistol":
			var own: bool = d.by == client.my_id and on_foot
			fx.pistol(d.pos, d.dir, d.far, d.on, hands.muzzle() if own else Vector3.INF)
			if people.has(d.by):
				people[d.by].shoot()
		"grenade":
			fx.grenade(d)
			if people.has(d.by):
				people[d.by].throw()
		"my_pistol":
			hands.shoot()
			look_kick += Vector2(randf_range(-0.005, 0.005), 0.017)
			fx.play_flat("pistol", -7)
			fx.flash(hands.muzzle(), 1.0, 5)
		"my_throw":
			hands.throw()
		"hurt":
			hud.hurt(d.dir)
		"mg_hit":
			hud.mark_hit(d.get("head", false))
			if on_foot:
				fx.play_flat("head" if d.get("head", false) else "tick", -8)
		"pay":
			hud.paid(d)
		"own":
			hud.own_changed()
		"chat":
			hud.chat(d)
		"notice":
			hud.say(d.text)

## Used to check the look of the game: --shots /folder [--autoplay]
func _take_shots() -> void:
	var n := 0
	var every := float(options.get("every", 6))
	while true:
		RenderingServer.render_loop_enabled = false      # drawing is slow without a graphics card
		if every > 0:
			await get_tree().create_timer(every).timeout
		else:                                            # one picture for each press of F12
			while not Input.is_physical_key_pressed(KEY_F12):
				await get_tree().process_frame
			while Input.is_physical_key_pressed(KEY_F12):
				await get_tree().process_frame
		RenderingServer.render_loop_enabled = true
		for _k in 3:
			await RenderingServer.frame_post_draw
		n += 1
		get_viewport().get_texture().get_image().save_png("%s/%s_%d.png" % [options.shots, options.get("name", "shot"), n])
		if every <= 0:
			continue
		if n == 2:
			cam_goal = 20.0
			cam_pitch = deg_to_rad(28)
		elif n == 3:
			cam_goal = 60.0
			cam_pitch = deg_to_rad(48)
