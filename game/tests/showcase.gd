extends Node
## Draws all four tanks and the damage effects to a picture: godot --path game res://tests/showcase.tscn -- OUT
func _ready() -> void:
	var out := OS.get_cmdline_user_args()[0]
	RenderingServer.render_loop_enabled = false
	var menu := Menu.new()
	menu.settings = ConfigFile.new()
	Keys.open(menu.settings)
	add_child(menu)
	await shot(out + "/menu.png")
	menu.queue_free()
	var g: Node = load("res://view/game.gd").new()
	g.client = GameClient.new()
	g.client.terrain = Terrain.load_map("farmland")
	g.world = Node3D.new()
	add_child(g.world)
	g._sky()
	var t: Terrain = g.client.terrain
	var tv := TerrainView.new()
	g.world.add_child(tv)
	tv.build(t)
	var fx := Effects.new()
	g.world.add_child(fx)
	fx.make_sounds()
	var at := Vector3(150, 0, 500)
	var views := []
	var sims := []
	for i in 6:
		var s := TankSim.new()
		s.setup([0, 1, 2, 3, 1, 2][i])
		s.spawn_at(Transform3D(Basis(Vector3.UP, -2.2 + i * 0.12), at + Vector3((i % 4) * 8.5 - 12 + i / 4 * 5, 0, -i / 4 * 11.0)), t)
		s.turret = -0.35 if i != 3 else 0.1
		var v := TankView.new()
		g.world.add_child(v)
		v.build(s.kind, i % 2)
		if i == 5:
			s.alive = false
		views.append(v)
		sims.append(s)
	var cam := Camera3D.new()
	cam.fov = 40
	g.world.add_child(cam)
	cam.look_at_from_position(at + Vector3(0, 13 + t.height(at.x, at.z), 27), at + Vector3(0, t.height(at.x, at.z) + 0.5, -4))
	var step := func(dt: float) -> void:
		for i in 6:
			views[i].follow(sims[i], {"gun_state": 2 if i == 4 else 0, "track_l": 0, "track_r": 2 if i in [1, 4] else 0, "engine": 1 if i == 4 else 0, "burning": i == 4}, dt)
	for k in 40:
		step.call(0.033)
		await get_tree().create_timer(0.033).timeout
	fx.muzzle(sims[0].muzzle(), sims[0].gun_dir())
	fx.impact({"id": 1, "pos": sims[2].pos + Vector3(0, 2, 1.2), "normal": Vector3(0, 0.4, 1).normalized(), "result": Defs.HIT_RICOCHET, "vel": Vector3(0.5, 0.8, 0.6), "done": true, "he": false})
	step.call(0.033)
	await get_tree().create_timer(0.05).timeout
	await shot(out + "/tanks.png")
	# drivers on foot: walking, repairing, crouched, lying down, dead; and a smoke cloud as it grows
	var n := 0
	for k in 5:
		var man := DriverSim.new()
		var p := at + Vector3(-6 + k * 2.4, 0, 9.5)
		man.pos = Vector3(p.x, t.height(p.x, p.z), p.z)
		man.yaw = -0.6
		man.stance = [0, 0, 1, 2, 0][k]
		var d := DriverView.new()
		g.world.add_child(d)
		d.build(k % 2 == 0)
		for _i in 30:
			man.pos.x += 0.05 if k == 0 else 0.0
			d.follow(man, k == 1, 0.033, 0.0)
		if k == 4:
			d.fall(man.pos, 1.0)
	cam.look_at_from_position(at + Vector3(-1, 5 + t.height(at.x, at.z), 19), at + Vector3(-1, t.height(at.x, at.z) + 0.8, 8))
	await shot(out + "/people.png")
	cam.look_at_from_position(at + Vector3(0, 13 + t.height(at.x, at.z), 37), at + Vector3(0, t.height(at.x, at.z) + 0.5, -4))
	fx.smoke_cloud(at + Vector3(-4, t.height(at.x, at.z), -2))
	for wait: float in [0.3, 1.0, 3.0]:
		await get_tree().create_timer(wait).timeout
		n += 1
		await shot(out + "/smoke%d.png" % n)
	get_tree().quit()

func shot(path: String) -> void:
	await get_tree().process_frame
	RenderingServer.render_loop_enabled = true
	for _k in 2:
		await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	RenderingServer.render_loop_enabled = false
