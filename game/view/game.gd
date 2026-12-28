extends Node
## The playable client: menu, battlefield view, camera and controls.

var options: Dictionary
var menu: Control
var hud: Hud
var client: GameClient
var holder: Node
var world: Node3D
var ground: TerrainView
var fx: Effects
var camera: Camera3D
var views: Dictionary = {}          # tank id -> TankView
var states: Dictionary = {}
var engine_sound: AudioStreamPlayer3D
var server_pid := -1
var settings := ConfigFile.new()
const SETTINGS := "user://settings.cfg"

var cam_yaw := 0.0
var cam_pitch := deg_to_rad(48)
var cam_dist := 48.0
var cam_goal := 48.0
var cam_focus := Vector3.ZERO
var lean := Vector3.ZERO
var turning := false
var aim_point := Vector3.ZERO
var chosen_shell := Defs.AP
var shake := 0.0
var bot: Bot
var was_loaded := true

func _ready() -> void:
	settings.load(SETTINGS)
	menu = Menu.new()
	menu.settings = settings
	add_child(menu)
	menu.join.connect(_join)
	menu.host.connect(_host)
	if options.has("connect"):
		menu.choice.name = options.get("name", menu.choice.name)
		menu.choice.team = 1 if options.get("team", "red") == "blue" else 0
		menu.choice.tank = maxi(0, Defs.TANK_IDS.find(options.get("tank", "drover")))
		_join(options.connect)
	elif options.has("host"):
		_host(options.host)
	if options.has("shots"):
		_take_shots()

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		if server_pid > 0:
			OS.kill(server_pid)
			server_pid = -1

func _host(map: String) -> void:
	var args := ["--headless"]
	if OS.has_feature("editor"):
		args += ["--path", ProjectSettings.globalize_path("res://")]
	args += ["--", "--server", "--hosted", "--map", map]
	server_pid = OS.create_process(OS.get_executable_path(), args)
	if server_pid <= 0:
		menu.say("Could not start the server.")
		return
	menu.say("Starting the server...")
	await get_tree().create_timer(1.5).timeout
	if not OS.is_process_running(server_pid):
		server_pid = -1
		menu.say("Could not start the server. Another one may already be running on this PC: join 127.0.0.1, or close it first.")
		return
	_join("127.0.0.1")

func _join(address: String) -> void:
	var to: Array = load("res://main.gd").parse_address(address)
	holder = Node.new()
	holder.name = "Session"
	get_parent().add_child(holder)
	client = GameClient.new()
	client.player_name = menu.choice.name
	client.want_team = menu.choice.team
	client.want_kind = menu.choice.tank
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
		for n: Node in [world, hud]:
			if n:
				n.queue_free()
		client = null
		holder = null
		world = null
		hud = null
		views.clear()
		states.clear()
		if server_pid > 0:
			OS.kill(server_pid)
			server_pid = -1
		menu.visible = true
		menu.say(why)).call_deferred()

func _enter() -> void:
	menu.visible = false
	world = Node3D.new()
	add_child(world)
	_sky()
	ground = TerrainView.new()
	world.add_child(ground)
	ground.build(client.terrain)
	fx = Effects.new()
	world.add_child(fx)
	fx.make_sounds()
	engine_sound = AudioStreamPlayer3D.new()
	engine_sound.stream = fx.sounds.engine
	engine_sound.unit_size = 18
	engine_sound.volume_db = -9
	world.add_child(engine_sound)
	engine_sound.play()
	camera = Camera3D.new()
	camera.fov = 45
	camera.near = 0.5
	camera.far = 2600
	world.add_child(camera)
	camera.make_current()
	cam_yaw = -PI / 2 if client.want_team == 0 else PI / 2
	hud = Hud.new()
	hud.game = self
	add_child(hud)
	if options.has("autoplay"):
		bot = Bot.new()
		bot.client = client
		holder.add_child(bot)

func _sky() -> void:
	var slug := client.terrain.slug
	var cold := slug in ["frozen_lake", "mountain_pass"]
	var hot := slug in ["desert_dunes", "quarry"]
	var wet := slug in ["marshland", "ruined_town"]
	var env := Environment.new()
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
	sun.directional_shadow_max_distance = [140, 260, 420][quality]
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL if quality == 0 else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.shadow_blur = 1.2
	world.add_child(sun)
	var port := world.get_viewport()
	port.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][quality]
	port.scaling_3d_scale = [0.75, 1.0, 1.0][quality]

func playing() -> bool:
	return client != null and hud != null and client.active

func _unhandled_input(e: InputEvent) -> void:
	if not playing():
		return
	if e is InputEventMouseButton:
		if e.button_index == MOUSE_BUTTON_WHEEL_UP:
			cam_goal = maxf(14.0, cam_goal * 0.87)
		elif e.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			cam_goal = minf(130.0, cam_goal * 1.15)
		elif e.button_index in [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
			turning = e.pressed
	elif e is InputEventMouseMotion and turning:
		cam_yaw -= e.relative.x * 0.005
		cam_pitch = clampf(cam_pitch + e.relative.y * 0.004, deg_to_rad(18), deg_to_rad(80))
	elif e is InputEventKey and e.pressed and not e.echo:
		match e.physical_keycode:
			KEY_1, KEY_2, KEY_3:
				chosen_shell = e.physical_keycode - KEY_1
			KEY_ESCAPE:
				hud.toggle_pause()
			KEY_BACKSPACE:
				client.net.respawn.rpc_id(1, client.me.kind)

func _process(dt: float) -> void:
	if client == null or hud == null or client.terrain == null:
		return
	if cam_focus == Vector3.ZERO:
		var m := client.terrain.size * 0.5
		cam_focus = Vector3(m, client.terrain.height(m, m), m)
	if not client.active:
		_camera(dt, cam_focus, false)
		return
	var me := client.me
	# between two simulation steps, slide along with the tank's speed
	var part := Engine.get_physics_interpolation_fraction() * Defs.TICK
	var ahead := -me.basis.z * me.speed() * part
	var shown := client.error + ahead
	_camera(dt, me.pos + shown, me.alive)
	_aim()
	if bot == null:
		var c := client.command
		var blocked := hud.paused
		c.throttle = 0.0 if blocked else float(Input.is_physical_key_pressed(KEY_W)) - float(Input.is_physical_key_pressed(KEY_S))
		c.steer = 0.0 if blocked else float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A))
		c.fire = not blocked and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		c.aim = aim_point
		c.shell = chosen_shell
	if me.shells[chosen_shell] == 0:
		chosen_shell = me.shell_type
	_show(me, {"gun_state": me.part(Defs.GUN), "track_l": me.part(Defs.TRACK_L), "track_r": me.part(Defs.TRACK_R), "engine": me.part(Defs.ENGINE), "burning": me.fire_time >= 0.0}, dt, shown)
	for r: GameClient.Remote in client.remotes.values():
		if not r.state.is_empty():
			_show(r.sim, r.state, dt, Vector3.ZERO)
	for id: int in views.keys():
		if id == client.my_id:
			continue
		var v: TankView = views[id]
		if not client.remotes.has(id):         # out of sight: fade away
			v.set_fade(v.fade - dt * 2.0)
			if v.fade <= 0.02:
				v.queue_free()
				views.erase(id)
		else:
			v.set_fade(minf(1.0, v.fade + dt * 4.0))
	ground.material.set_shader_parameter("viewer", me.pos)
	ground.material.set_shader_parameter("sight", me.sight() if me.alive else 1.0)
	engine_sound.position = me.pos
	engine_sound.pitch_scale = lerpf(engine_sound.pitch_scale, 0.75 + absf(me.speed()) * 0.055 + absf(client.command.throttle) * 0.18, minf(1, dt * 4))
	engine_sound.stream_paused = not me.alive or me.part(Defs.ENGINE) == Defs.BROKEN
	fx.listener = camera.global_position
	var loaded := me.reload <= 0.0
	if loaded and not was_loaded and me.alive:
		fx.play("reload", me.pos, 0)
	was_loaded = loaded

func _show(s: TankSim, state: Dictionary, dt: float, offset: Vector3) -> void:
	var v: TankView = views.get(s.id)
	if v == null:
		v = TankView.new()
		world.add_child(v)
		views[s.id] = v
		v.build(s.kind, s.team)
		if s.id != client.my_id:
			v.set_fade(0.05)
	elif v.kind != s.kind or v.team != s.team:
		v.build(s.kind, s.team)
	v.follow(s, state, dt, offset)

func _camera(dt: float, target: Vector3, alive: bool) -> void:
	cam_dist = lerpf(cam_dist, cam_goal, minf(1.0, dt * 9))
	if absf(Input.get_axis("ui_left", "ui_right")) > 0.1:
		cam_yaw -= Input.get_axis("ui_left", "ui_right") * dt * 1.6
	# lean toward the pointer, to look ahead of the tank
	var view := get_viewport().get_visible_rect().size
	var m := (get_viewport().get_mouse_position() / view * 2.0 - Vector2.ONE).clamp(-Vector2.ONE, Vector2.ONE)
	if bot or turning:
		m = Vector2.ZERO
	var want := Basis(Vector3.UP, cam_yaw) * Vector3(m.x, 0, m.y) * cam_dist * 0.42 if alive else Vector3.ZERO
	lean = lean.lerp(want, minf(1.0, dt * 4))
	cam_focus = target
	var look := target + lean
	look.y = lerpf(target.y, client.terrain.height(look.x, look.z), 0.6) + 1.5
	var back := Basis(Vector3.UP, cam_yaw) * Basis(Vector3.RIGHT, -cam_pitch) * Vector3(0, 0, cam_dist)
	var at := look + back
	at.y = maxf(at.y, client.terrain.height(at.x, at.z) + 3.0)
	shake = move_toward(shake, 0.0, dt * 2.5)
	at += Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * shake * shake * 0.8
	camera.look_at_from_position(at, look)

func _aim() -> void:
	var mouse := get_viewport().get_mouse_position()
	var from := camera.project_ray_origin(mouse)
	var dir := camera.project_ray_normal(mouse)
	var hit := client.terrain.raycast(from, from + dir * 900.0)
	var dist := from.distance_to(hit) if hit != Vector3.INF else 900.0
	aim_point = from + dir * dist
	for r: GameClient.Remote in client.remotes.values():
		var s := r.sim
		if not s.alive or s.spec.is_empty() or (s.pos - from).cross(dir).length() > 6.0:
			continue
		var inv := s.basis.transposed()
		for box in Ballistics.outer_boxes(s.spec):
			var q := Ballistics._ray_tank(s, box, inv * (from - s.pos), inv * dir)
			if not q.is_empty() and q[0] > 0.0 and q[0] < dist:
				dist = q[0]
				aim_point = from + dir * dist

func _on_event(kind: String, d: Dictionary) -> void:
	if fx == null or hud == null:
		return
	var me := client.me
	match kind:
		"my_shot":
			fx.muzzle(me.muzzle(), me.gun_dir())
			shake = 0.8
			if views.has(me.id):
				views[me.id].kick()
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
			if d.pos.distance_to(me.pos) < 12.0:
				shake = maxf(shake, 0.9)
			hud.hit(d)
		"lost":
			if d.seen:
				var at := Vector3.ZERO
				if d.id == client.my_id:
					at = me.pos
				elif client.remotes.has(d.id):
					at = client.remotes[d.id].sim.pos
				if at != Vector3.ZERO:
					fx.explosion(at + Vector3.UP, 1.4)
			hud.lost(d)
		"notice":
			hud.say(d.text)

## Used to check the look of the game: --shots /folder --autoplay
func _take_shots() -> void:
	var n := 0
	var every := float(options.get("every", 6))
	while true:
		RenderingServer.render_loop_enabled = false      # drawing is slow without a graphics card
		await get_tree().create_timer(every).timeout
		RenderingServer.render_loop_enabled = true
		for _k in 3:
			await RenderingServer.frame_post_draw
		n += 1
		get_viewport().get_texture().get_image().save_png("%s/%s_%d.png" % [options.shots, options.get("name", "shot"), n])
		if n == 2:
			cam_goal = 20.0
			cam_pitch = deg_to_rad(28)
		elif n == 3:
			cam_goal = 75.0
			cam_pitch = deg_to_rad(52)
