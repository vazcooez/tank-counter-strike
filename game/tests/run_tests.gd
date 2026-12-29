extends SceneTree
## Run: godot --headless --path game -s tests/run_tests.gd
var failed := 0
var count := 0

func check(ok: bool, what: String) -> void:
	count += 1
	if not ok:
		failed += 1
	print(("  ok    " if ok else "  FAIL  ") + what)

func flat() -> Terrain:
	var t := Terrain.new()
	t.size = 1000.0
	t.cell = t.size / (Terrain.N - 1)
	t.heights.resize(Terrain.N * Terrain.N)
	t.ground.resize(Terrain.N * Terrain.N)
	t.trees.resize(Terrain.N * Terrain.N)
	return t

func ramp(deg: float) -> Terrain:
	var t := flat()
	for j in Terrain.N:
		for i in Terrain.N:
			t.heights[j * Terrain.N + i] = i * t.cell * tan(deg_to_rad(deg))
	return t

func make(kind: int, t: Terrain, x := 500.0, z := 500.0, yaw := 0.0) -> TankSim:
	var s := TankSim.new()
	s.setup(kind)
	s.spawn_at(Transform3D(Basis(Vector3.UP, yaw), Vector3(x, 0, z)), t)
	return s

func input(th := 0.0, st := 0.0, aim := Vector3(500, 1, 0), fire := false, shell := 0) -> Dictionary:
	return {"throttle": th, "steer": st, "aim": aim, "fire": fire, "shell": shell}

func shell(from: Vector3, to: Vector3, type := 0, pen := [120, 100]) -> Ballistics.Shell:
	var s := Ballistics.Shell.new()
	s.pos = from
	s.vel = (to - from).normalized() * 800.0
	s.type = type
	s.pen = pen
	s.travelled = 100.0
	return s

func run(s: TankSim, i: Dictionary, sec: float, t: Terrain, others: Array = []) -> void:
	for _k in int(sec / Defs.TICK):
		s.step(i, Defs.TICK, t, others)

func _init() -> void:
	seed(1)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var t := flat()
	print("Movement")
	for k in 4:
		var s := make(k, t)
		var top: float = s.spec.speed_kmh[0]
		run(s, input(1), 1.0, t)
		var early := s.speed() * 3.6
		run(s, input(1), 14.0, t)
		check(early < top * 0.75 and absf(s.speed() * 3.6 - top) < 1.5, "%s builds up to %d km/h (%.0f after 1 s, %.1f after 15 s)" % [s.spec.name, top, early, s.speed() * 3.6])
		var v := s.speed()
		run(s, input(), 1.0, t)
		check(s.speed() > 0.3 * v and s.speed() < v, "%s coasts when the throttle is released" % s.spec.name)
	var p := make(1, t)
	run(p, input(0, 1), 2.0, t)
	check(p.pos.distance_to(Vector3(500, 0, 500)) < 0.2 and p.yaw < -0.5, "Pivots on the spot, D turns right (%.0f deg)" % rad_to_deg(p.yaw))
	p = make(1, t)
	p.hp[Defs.TRACK_L] = 0.0
	run(p, input(1), 4.0, t)
	check(p.pos.distance_to(Vector3(500, 0, 500)) < 4.0 and absf(p.yaw) > 0.3, "A broken left track leaves only a turn on the spot")
	p = make(1, t)
	p.hp[Defs.ENGINE] = 0.0
	run(p, input(1, 1), 3.0, t)
	check(p.pos.distance_to(Vector3(500, 0, 500)) < 0.01, "A broken engine stops all movement")
	var hill := ramp(20)
	p = make(1, hill, 300, 500, -PI / 2)
	run(p, input(1), 10.0, hill)
	check(p.speed() > 0.5 and p.speed() * 3.6 < 40, "Climbs a 20 degree slope slower than on the flat (%.0f km/h)" % (p.speed() * 3.6))
	var x := p.pos.x
	run(p, input(), 4.0, hill)
	x = p.pos.x
	run(p, input(), 3.0, hill)
	check(absf(p.pos.x - x) < 0.05, "Holds still on that slope")
	var cliff := ramp(35)
	p = make(1, cliff, 300, 500, -PI / 2)
	run(p, input(1), 6.0, cliff)
	check(p.pos.x < 301.0, "Cannot climb 35 degrees")
	p = make(1, t)
	run(p, input(0, 0, Vector3(1000, 1, 500)), 1.0, t)
	check(absf(rad_to_deg(p.turret) + 28.0) < 2.0, "Turret turns at its own rate (%.0f deg in 1 s)" % rad_to_deg(p.turret))
	p = make(3, t)
	run(p, input(0, 0, Vector3(1000, 1, 500)), 5.0, t)
	check(absf(rad_to_deg(p.turret) + 12.0) < 0.1, "Thornback's gun stops at 12 degrees")
	var a := make(1, t, 500, 500)
	var b := make(1, t, 500, 480)
	run(a, input(1), 8.0, t, [a, b])
	check(a.pos.z > 485.0, "Tanks do not drive through each other")

	print("Damage")
	var shoot := func(kind: int, from: Vector3, at: Vector3, type: int, pen: Array) -> Dictionary:
		var target := make(kind, t)
		var sh := shell(from, at, type, pen)
		return Ballistics.hit_tank(sh, at - from + (at - from).normalized() * 5.0, target, rng)
	var r: Dictionary = shoot.call(1, Vector3(500.3, 1.25, 400), Vector3(500.3, 1.25, 497), 0, [120, 100])
	check(r.result == Defs.HIT_PIERCED, "Drover pierces a Drover's front at 100 m")
	r = shoot.call(2, Vector3(500.3, 1.25, 400), Vector3(500.3, 1.25, 497), 0, [120, 100])
	check(r.result == Defs.HIT_STOPPED and r.parts.is_empty(), "Drover is stopped by a Bulwark's front, and nothing breaks")
	r = shoot.call(1, Vector3(500, 1.1, 600), Vector3(500, 1.1, 503), 0, [120, 100])
	check(r.result == Defs.HIT_PIERCED and r.parts.has(Defs.ENGINE), "A shot into the rear hits the engine")
	r = shoot.call(1, Vector3(400, 0.85, 499.6), Vector3(498.5, 0.85, 499.6), 0, [120, 100])
	check(r.parts.has(Defs.TRACK_L) and r.parts.has(Defs.AMMO), "A left side shot hits the track, then the ammunition")
	r = shoot.call(1, Vector3(400, 0.3, 499.6), Vector3(498.5, 0.3, 499.6), 0, [120, 100])
	check(r.parts.keys() == [Defs.TRACK_L], "A low shot hits only the track")
	r = shoot.call(1, Vector3(470, 1.3, 495.4), Vector3(500, 1.3, 497.2), 0, [120, 100])
	check(not r.is_empty() and r.result == Defs.HIT_RICOCHET and not r.done, "A glancing hit ricochets and flies on")
	r = shoot.call(2, Vector3(500, 1.2, 400), Vector3(500, 1.2, 497), Defs.HE, [120, 100])
	check(r.result != Defs.HIT_PIERCED and (r.parts.has(Defs.TRACK_L) or r.parts.has(Defs.TRACK_R)), "High-explosive hurts tracks without piercing")
	p = make(1, t)
	p.shells = PackedInt32Array([1, 0, 0])
	var shots := 0
	for _k in 900:
		if p.step(input(0, 0, Vector3(500, 1, 0), true), Defs.TICK, t, []):
			shots += 1
	check(shots == 1, "No shells left means no more shots")

	print("Maps")
	for slug in Defs.MAPS:
		var m := Terrain.load_map(slug)
		var ok := true
		for team in 2:
			for slot in 20:
				var s := TankSim.new()
				s.setup(2)
				s.spawn_at(m.spawn(team, slot), m)
				ok = ok and s._blocked_points(s.pos, s.yaw, m) == 0
		check(ok, "%s: all 40 spawn places are clear" % slug)
	light_tanks()
	keys_and_people()
	dark_ground()
	equipment(t)
	var outside := true
	var view := TankView.new()
	var plan := PackedVector2Array([Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)])
	for mesh: ArrayMesh in [view._prism(PackedVector2Array([Vector2(-1, 0), Vector2(-1, 1), Vector2(1, 1), Vector2(1, 0)]), 1.0), view._loft(plan, 0.0, 1.0, 0.8)]:
		var f := mesh.get_faces()
		var room := 0.0
		for i in range(0, f.size(), 3):
			room += f[i].cross(f[i + 2]).dot(f[i + 1])
		outside = outside and room > 0.0
	view.free()
	check(outside, "Every tank shows its outside, not its inside")
	var worn := TankSim.new()
	worn.setup(1)
	worn.hp.resize(Defs.PARTS)
	worn.hp.fill(100.0)
	worn.alive = true
	var bars: Array = [worn.condition()]
	worn.hp[Defs.TRACK_L] = 0.0
	bars.append(worn.condition())
	worn.hp[Defs.AMMO] = 20.0
	bars.append(worn.condition())
	worn.fire_time = 1.5
	bars.append(worn.condition())
	check(is_equal_approx(bars[0], 100.0) and is_equal_approx(bars[1], 91.0) and is_equal_approx(bars[2], 20.0) and is_equal_approx(bars[3], 10.0), "The health bar falls with every damaged part, and most with hurt ammunition or fire")
	print("%d checks, %d failed" % [count, failed])
	quit(1 if failed else 0)

func dark_ground() -> void:
	print("Darkened ground")
	for slug: String in ["farmland", "ruined_town", "deep_forest", "mountain_pass"]:
		var m := Terrain.load_map(slug)
		var same := 0
		var hidden := 0
		var dice := RandomNumberGenerator.new()
		dice.seed = 11
		var t0 := Time.get_ticks_msec()
		var eye := Vector3.ZERO
		for k in 5:
			var x := m.size * dice.randf_range(0.3, 0.7)
			var z := m.size * dice.randf_range(0.3, 0.7)
			while m.solid(x, z):
				x += 3.0
			eye = Vector3(x, m.height(x, z) + 2.6, z)
			var seen := SightMap.sweep(m, eye, 400.0)
			for j in 400:
				var w := dice.randi() % SightMap.WAYS
				var row := dice.randi_range(3, 99)
				var a := TAU * (w + 0.5) / SightMap.WAYS
				var p := Vector3(eye.x + cos(a) * row * 4.0, 0, eye.z + sin(a) * row * 4.0)
				if p.x < 5 or p.z < 5 or p.x > m.size - 5 or p.z > m.size - 5 or m.building_at(p.x, p.z) >= 0:
					same += 1
					continue
				p.y = m.height(p.x, p.z) + SightMap.TALL
				var real := m.line_of_sight(eye, p)
				hidden += int(not real)
				same += int(real == (seen[row * SightMap.WAYS + w] > 0))
		check(same >= 1960, "%s: dark ground matches the server's sight rule in %.1f%% of 2000 spots, %d hidden (%d ms each)" % [slug, same / 20.0, hidden, (Time.get_ticks_msec() - t0) / 5])

## Every piece of equipment must do what the shop says.
func equipment(t: Terrain) -> void:
	print("Equipment")
	var with := func(kind: int, items: Array) -> TankSim:
		var s := make(kind, t)
		for i: String in items:
			s.items[i] = true
		s.setup(kind)
		return s
	var s: TankSim = with.call(1, ["track_links", "sandbags"])
	check(s.spec.armor.front == 100 and absf(s.spec.speed_kmh[0] - 45 * 0.97) < 0.01, "Track links add 10 mm in front, sandbags cost 3% speed")
	for c: Array in [["wet_stowage", Defs.AMMO], ["fuel_seal", Defs.FUEL]]:
		check(is_equal_approx(Ballistics.soften(with.call(1, [c[0]]), c[1]), 1.0 / 1.5) and Ballistics.soften(with.call(1, []), c[1]) == 1.0, "%s protects its part" % c[0])
	var hurt := []
	for k in 2:
		var dice := RandomNumberGenerator.new()
		dice.seed = 9
		var out := {}
		Ballistics._blast(with.call(1, ["sandbags"] if k else []), Vector3(-1.5, 0.5, 0), 1.9, out, dice)
		hurt.append(out[Defs.TRACK_L])
	check(is_equal_approx(hurt[1], hurt[0] * 0.6), "Sandbags take 40% off high-explosive")
	var turned := []
	for c: Array in [[[], 100.0], [["power_traverse"], 100.0], [["power_traverse"], 0.0]]:
		s = with.call(1, c[0])
		s.hp[Defs.ENGINE] = c[1]
		for _k in 30:
			s.step(input(0, 0, s.pos + s.basis * Vector3(-300, 1, 1)), Defs.TICK, t, [])
		turned.append(s.turret)
	check(is_equal_approx(turned[1], turned[0] * 1.35) and is_equal_approx(turned[2], turned[0]), "The powered turret turns 35% faster, but not with a broken engine")
	s = with.call(1, ["wide_tracks"])
	check(s.ground_speed(Defs.MUD) > 0.6 and s.ground_speed(Defs.ROAD) == 1.0 and s.ground_speed(Defs.ICE) == Defs.GROUND_SPEED[Defs.ICE], "Wide tracks help in mud, not on roads or ice")
	var waits := []
	for items: Array in [[], ["ready_rack"]]:
		s = with.call(1, items)
		s.shells = PackedInt32Array([5, 5, 0])
		var i := input(0, 0, s.pos + Vector3(0, 1, -100))
		i.shell = Defs.HE
		s.step(i, Defs.TICK, t, [])
		waits.append(s.reload + Defs.TICK)
	check(is_equal_approx(waits[1], waits[0] * 0.5), "A ready rack halves the change of shell type")
	var rig := Rig.new()
	rig.tank = with.call(1, ["binoculars"])
	rig.inside = false
	check(is_equal_approx(rig.sight(), Defs.FOOT_SIGHT * 1.6), "Binoculars help on foot")
	rig.tank = with.call(1, ["camo", "wide_tracks"])
	var b := PackedByteArray()
	Wire.pack_other(b, rig, false, 1000.0, rig.tank.gear() | Defs.GEAR_SMOKE)
	check(b.size() == Wire.OTHER_SIZE and Wire.unpack_other(b, 0, 1000.0).gear == (1 << 4 | 1 << 6 | 1 << 9), "Others see what is fitted outside")

## Forty tanks must stay cheap to draw, and mending them all at a new round must build nothing.
func light_tanks() -> void:
	var most := 0
	var same := true
	for kind in Defs.TANK_IDS.size():
		var v := TankView.new()
		v.build(kind, true)
		v._fit((1 << 10) - 1)
		var parts := v.find_children("*", "GeometryInstance3D", true, false)
		most = maxi(most, parts.size())
		var at := v.turret_node.transform
		var paint := v.paint
		v._wreck()
		same = same and v.paint != paint and v.turret_node.transform != at
		v._mend()
		same = same and v.paint == paint and v.turret_node.transform == at and v.find_children("*", "GeometryInstance3D", true, false) == parts
		var w := TankView.new()
		w.build(kind, true)
		same = same and w.find_children("*", "MeshInstance3D", true, false)[0].mesh == parts[0].mesh
		v.free()
		w.free()
	check(most <= 28, "A tank with all equipment is at most 28 drawn parts (now %d)" % most)
	check(same, "A wreck is mended without building it again, and tanks of a type share their shapes")
	check(Defs.TANK_IDS.map(func(id: String) -> int: return int(Defs.tank(Defs.TANK_IDS.find(id)).zoom)) == [1, 2, 2, 3], "Turret sights magnify up to 1, 2, 2 and 3 times")

func keys_and_people() -> void:
	var f := ConfigFile.new()
	Keys.open(f)
	Keys.put(f, "throw", KEY_F)              # the same key as the extinguisher in the tank: allowed
	check(Keys.on.throw == KEY_F and Keys.on.douse == KEY_F, "A tank key and a crew key may be the same")
	Keys.put(f, "jump", KEY_E)               # E is used everywhere: the two change places
	check(Keys.on.jump == KEY_E and Keys.on.use == KEY_SPACE, "A key used everywhere is swapped, not doubled")
	Keys.reset(f)
	var v := DriverView.new()
	v.build(true)
	var d := DriverSim.new()
	for k in 40:
		d.pos.x += 0.1
		v.follow(d, false, 0.033, 0.0)
	var man := v.man
	var gap: float = (man.place["hand_R"] as Vector3).distance_to(man.gun.position)
	check(gap < 0.12, "The right hand holds the pistol while running (%.2f m)" % gap)
	var feet := minf(man.place["foot_L"].y, man.place["foot_R"].y)
	check(feet > 0.02 and feet < 0.2, "One foot is on the ground while running (%.2f m)" % feet)
	v.free()
