extends SceneTree
## Computer players find their way on every map, and decide sensibly without shells or without a tank.
## Run: godot --headless --path game -s tests/bot_tests.gd [-- map ...]
var failed := 0
var count := 0

func check(ok: bool, what: String) -> void:
	count += 1
	failed += int(not ok)
	print(("  ok    " if ok else "  FAIL  ") + what)

## A computer player without a network, alone on a map.
func alone(t: Terrain, kind: int, team: int, slot: int, luck: int) -> Bot:
	var c := GameClient.new()
	c.terrain = t
	c.practice = true
	c.living = true
	c.my_id = 1
	c.me.id = 1
	c.me.team = team
	c.me.setup(kind)
	c.rig.start(t.spawn(team, slot), t)
	c.round_info.phase = Defs.ROUND
	c.round_info.number = 1
	c.command.aim = c.me.pos + Vector3.FORWARD * 100.0
	var b := Bot.new()
	b.client = c
	b.rng.seed = luck
	b.turn_of = luck % 2
	return b

func step(b: Bot, others: Array) -> void:
	b._physics_process(Defs.TICK)
	b.client.rig.step(b.client.command, Defs.TICK, b.client.terrain, others)

func done(b: Bot) -> void:
	b.client.free()
	b.free()

func _init() -> void:
	print("Finding a way")
	var maps: Array = OS.get_cmdline_user_args()
	for m: String in maps if maps else Defs.MAPS:
		var t := Terrain.load_map(m)
		var there := 0
		var walked := 0
		var still := 0.0
		var all := 0.0
		for n in 8:
			var b := alone(t, n % 4, n / 4, n * 2 + 1, n + 1)
			var goal := t.spawn(1 - n / 4, 7).origin
			var reached := false
			var from := b.client.me.pos
			for k in 30 * 300:
				step(b, [b.client.me])
				if k % 150 == 149:                 # every five seconds
					all += 1.0
					if b.client.rig.at().distance_to(from) < 2.0:
						still += 1.0
						if OS.has_environment("WHERE"):
							print("%s kind %d t=%d at (%.1f, %.1f) yaw %.0f cmd %.1f %.1f next %s blocked %d up %.2f" % [m, n % 4, k / 30, b.client.me.pos.x, b.client.me.pos.z, rad_to_deg(b.client.me.yaw), b.client.command.throttle, b.client.command.steer, b.way[b.way_at] - b.client.me.pos if b.way.size() else "none", b.client.me._blocked_points(b.client.me.pos, b.client.me.yaw, t), b.client.me.basis.z.y])
					from = b.client.rig.at()
				if Vector2(b.client.rig.at().x - goal.x, b.client.rig.at().z - goal.z).length() < 220.0:
					reached = true
					break
			there += int(reached)
			walked += int(reached and not b.client.rig.inside)
			done(b)
		check(there == 8 and walked < 2 and still / all < 0.05, "%s: %d of 8 reach the enemy's side, %d of them on foot, standing still %.0f%% of the time" % [m, there, walked, 100.0 * still / all])
	print("Deciding")
	var t := Terrain.load_map("farmland")
	var c: GameClient
	var b := alone(t, 1, 0, 7, 3)
	c = b.client
	c.roster = {1: {"team": 0, "living": true}, 2: {"team": 1, "living": true}}
	c.me.shells.fill(0)
	b.sweep.clear()
	for k in 30 * 5:
		step(b, [c.me])
	check(not c.rig.inside, "Without shells the crew leaves the tank")
	var out := c.rig.driver.pos
	for k in 30 * 30:
		step(b, [c.me])
	check(not c.rig.inside and c.rig.driver.pos.distance_to(out) > 80.0, "and runs toward the enemy instead of waiting or climbing back in")
	var w := GameClient.Walker.new()
	w.id = 2
	w.man.alive = true
	w.man.pos = c.rig.driver.pos + Vector3(0, 0, 25)
	w.man.pos.y = t.height(w.man.pos.x, w.man.pos.z)
	c.walkers[2] = w
	var pulls := 0
	for k in 30 * 8:
		step(b, [c.me])
		pulls += int(c.command.fire)
	check(pulls > 3, "It shoots at an enemy on foot")
	c.walkers.clear()
	var r := GameClient.Remote.new()
	r.id = 2
	r.sim.id = 2
	r.sim.team = 1
	r.sim.setup(1)
	r.sim.spawn_at(Transform3D(Basis(), c.rig.driver.pos + Vector3(0, 0, 60)), t)
	r.state = {"manned": true}
	c.remotes[2] = r
	pulls = 0
	for k in 30 * 25:
		step(b, [c.me, r.sim])
		pulls += int(c.command.smoke)
	check(pulls > 0 and c.rig.driver.pos.distance_to(r.sim.pos) < 45.0, "It runs up to an enemy tank and throws grenades")
	done(b)
	b = alone(t, 3, 0, 7, 3)                # the tank destroyer cannot turn its gun far
	c = b.client
	c.roster = {1: {"team": 0, "living": true}, 2: {"team": 1, "living": true}}
	c.me.spawn_at(Transform3D(Basis(Vector3.UP, 0.0), t.spawn(0, 7).origin), t)
	r.sim.spawn_at(Transform3D(Basis(Vector3.UP, 1.0), c.me.pos + Vector3(50, 0, 60)), t)
	c.remotes[2] = r
	var full := c.me.shells[0]
	for k in 30 * 20:
		step(b, [c.me, r.sim])
	check(c.me.shells[0] < full, "The tank destroyer turns its hull to an enemy behind it, and fires")
	c.remotes.clear()
	c.roster[2].living = false
	c.me.hp[Defs.TRACK_L] = 0.0
	var worked := 0
	for k in 30 * 20:
		step(b, [c.me])
		worked += int(c.command.repair)
	check(not c.rig.inside and worked > 60, "It climbs out and repairs a broken track when no enemy is in sight")
	done(b)
	print("%d checks, %d failed" % [count, failed])
	quit(1 if failed else 0)
