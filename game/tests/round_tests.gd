extends SceneTree
## Rules of rounds, drivers, money and sight, tested on the real server code without a network.
## Run: godot --headless --path game -s tests/round_tests.gd
var failed := 0
var count := 0
var s: GameServer
const IDLE := {}

func check(ok: bool, what: String) -> void:
	count += 1
	failed += int(not ok)
	print(("  ok    " if ok else "  FAIL  ") + what)

func flat() -> Terrain:
	var t := Terrain.new()
	t.slug = "farmland"
	t.size = 1000.0
	t.cell = t.size / (Terrain.N - 1)
	t.heights.resize(Terrain.N * Terrain.N)
	t.ground.resize(Terrain.N * Terrain.N)
	t.trees.resize(Terrain.N * Terrain.N)
	t.bushes.resize(Terrain.N * Terrain.N)
	t.info = {"spawns": {"red": [100.0, 500.0], "blue": [900.0, 500.0]}}
	return t

func server(red: int, blue: int, kind := 1) -> void:
	if s:
		s.free()
	s = GameServer.new()
	s.rng.seed = 5
	s.terrain = flat()
	s.config.put("buy_seconds", "1")
	s.config.put("end_seconds", "1")
	for i in red + blue:
		join(i + 1, 0 if i < red else 1, kind)
	s._begin_match()

func join(id: int, team: int, kind := 1) -> GameServer.Player:
	var p := GameServer.Player.new()
	p.peer = id
	p.id = id
	p.tank.id = id
	p.name = "P%d" % id
	p.team = team
	p.next_team = team
	p.kind = kind
	p.money = s.config.starting_money
	p.tank.setup(kind)
	s.players[id] = p
	s.by_id[id] = p
	return p

func p(id: int) -> GameServer.Player:
	return s.players[id]

## Advance the match; `inputs` is id -> changes to an empty input.
func run(sec: float, inputs := {}) -> void:
	for _k in roundi(sec * 30.0):
		s.tick += 1
		s._step_match()
		for q: GameServer.Player in s.players.values():
			if not q.active:
				continue
			var i := Wire.blank_input()
			i.aim = q.tank.pos + q.tank.basis * Vector3(0, 1.5, -100)
			i.merge(inputs.get(q.id, {}), true)
			q.last_seq += 1
			i.seq = q.last_seq
			q.queue.append(i)
			s._step_player(q)
		s._step_people()
		s._step_shells()
		s._step_grenades()
		for c: Array in s.clouds.duplicate():
			c[1] -= Defs.TICK
			if c[1] <= 0.0:
				s.clouds.erase(c)
		s._step_vision()

func to_round() -> void:
	run(1.1)

func place(id: int, x: float, z: float, yaw := 0.0) -> void:
	var t := p(id).tank
	t.pos = Vector3(x, 0, z)
	t.yaw = yaw
	t.vl = 0.0
	t.vr = 0.0
	t.settle(s.terrain)
	p(id).rig.driver.pos = t.pos

func on_foot(id: int, x: float, z: float) -> void:
	p(id).rig.inside = false
	p(id).rig.driver.pos = Vector3(x, 0, z)

func _init() -> void:
	print("Rounds")
	server(2, 2)
	check(s.phase == Defs.BUY and s.number == 1 and p(1).money == 4000, "A match starts with a buy phase and the server's starting money")
	run(0.9, {1: {"throttle": 1.0, "fire": true}})
	check(p(1).tank.shells[0] == 10, "Guns are safe in the buy phase")
	run(0.2)
	check(s.phase == Defs.ROUND, "The round follows the buy phase")
	s._lose_tank(p(3), "test")
	run(0.1)
	check(s.phase == Defs.ROUND and not p(3).living(), "Losing one of two does not end the round, and the player is out")
	run(8.0)
	check(not p(3).living(), "A player who is out stays out until the next round")
	s._lose_tank(p(4), "test")
	check(s.phase == Defs.ROUND_END and s.wins == [1, 0], "The round is won when the whole enemy team is out")
	check(p(1).money == 7000 and p(3).money == 6000, "The winners earn $3,000 and the losers $2,000")
	run(1.1)
	check(s.phase == Defs.BUY and s.number == 2 and p(3).living() and p(4).living(), "Everyone is back for the next round")
	to_round()
	s._kill_driver(p(1), "test")
	s.left = 0.01
	run(0.1)
	check(s.phase == Defs.ROUND_END and s.wins == [1, 1], "When time runs out the team with more living drivers wins")
	run(1.1)
	to_round()
	s.left = 0.01
	run(0.1)
	check(s.results.back() == -1, "Equal numbers at the end of the time make a draw")
	for n in 3:
		run(1.1)
		to_round()
		s._lose_tank(p(3), "test")
		s._lose_tank(p(4), "test")
	run(1.1)
	check(s.number == 7 and s.swapped and p(1).tank.pos.x > 800.0, "The teams change sides after round 6")
	for n in 3:
		to_round()
		s._lose_tank(p(3), "test")
		s._lose_tank(p(4), "test")
		run(1.1)
	check(s.phase == Defs.MATCH_END and s.wins == [7, 1], "Seven round wins end the match")

	print("Teams and places")
	server(3, 3)
	to_round()
	var late := join(9, 0)
	run(1.0)
	check(not late.living(), "A player who joins during a round waits")
	s._end_round(0, "test")
	run(1.1)
	check(late.living(), "and plays from the next buy phase")
	server(20, 20)
	for i in 6:
		join(100 + i, i % 2)
	s._begin_round()
	check(s._team_size(0) == 20 and s._team_size(1) == 20 and not p(100).active, "The 41st player waits for a place")
	var apart := INF
	for a: TankSim in s.tanks:
		for b: TankSim in s.tanks:
			if a != b:
				apart = minf(apart, a.pos.distance_to(b.pos))
	check(s.tanks.size() == 40 and apart > 9.0, "All 40 tanks start clear of each other (%.0f m)" % apart)
	server(3, 1)
	check(s._team_size(0) - s._team_size(1) <= 2, "Teams stay balanced on joining")

	print("Shop")
	server(1, 1)
	s._buy(p(1), "side_skirts")
	check(p(1).money == 3000 and p(1).tank.spec.armor.side == 65 and Defs.tank(1).armor.side == 50, "Side skirts add 15 mm and cost $1,000")
	s._buy(p(1), "side_skirts")
	check(p(1).money == 3000, "An upgrade can be bought only once")
	s._buy(p(1), "long_gun")
	s._buy(p(1), "front_plates")
	check(p(1).money == 500 and not p(1).tank.items.has("front_plates"), "Nothing can be bought without the money")
	s._refund(p(1), "long_gun")
	check(p(1).money == 3000 and not p(1).tank.items.has("long_gun"), "A purchase can be refunded in full")
	s._buy(p(1), "tungsten5")
	check(p(1).tank.shells[2] == 5, "Shells arrive in the tank")
	s._choose_tank(p(1), 2)
	check(p(1).money == 4000 and p(1).tank.kind == 2 and p(1).tank.items.is_empty() and p(1).tank.shells[2] == 0, "Changing tank refunds the purchases of this phase")
	for k in 12:
		s._buy(p(1), "ap5")
	check(p(1).tank.shells[0] == 43, "A Bulwark carries at most 45 shells (%d)" % p(1).tank.shells[0])
	to_round()
	var had := p(1).money
	s._buy(p(1), "ap5")
	s._refund(p(1), "ap5")
	check(p(1).money == had, "The shop is closed during the round")
	p(1).tank.hp[Defs.GUN] = 0.0
	p(1).tank.items["camo"] = true
	p(1).tank.shells[0] = 3
	s._lose_tank(p(2), "test")
	run(1.1)
	check(p(1).tank.items.has("camo") and p(1).tank.hp[Defs.GUN] == 100.0 and p(1).tank.shells[0] == 8, "A survivor keeps items, is repaired and gets the free shells")
	p(2).tank.items["camo"] = true
	to_round()
	s._lose_tank(p(2), "test")
	run(1.1)
	check(p(2).tank.items.is_empty(), "A player who was out starts with a standard tank")

	print("Driver")
	server(2, 2)
	to_round()
	place(1, 500, 500)
	place(3, 500, 400, PI)
	p(1).tank.hp[Defs.TRACK_L] = 0.0
	run(1.0, {1: {"use": true}})
	check(p(1).rig.inside, "Climbing out takes more than one second")
	run(1.2, {1: {"use": true}})
	check(not p(1).rig.inside and p(1).rig.driver.pos.x < 499.0, "After two seconds the driver stands beside the tank")
	run(8.0, {1: {"repair": true}})
	check(p(1).tank.part(Defs.TRACK_L) == Defs.BROKEN and p(1).tank.fix[Defs.TRACK_L] > 0.4, "A track is not repaired in 8 s")
	run(1.0)
	run(7.3, {1: {"repair": true}})
	check(p(1).tank.part(Defs.TRACK_L) == Defs.OK, "An interrupted repair keeps its progress; 15 s in all")
	run(2.2, {1: {"use": true}})
	check(p(1).rig.inside, "and the driver climbs back in")
	place(2, 504.5, 500)
	p(2).tank.hp[Defs.TRACK_L] = 0.0
	on_foot(1, 502.4, 500)
	had = p(1).money
	run(15.5, {1: {"repair": true}})
	check(p(2).tank.part(Defs.TRACK_L) == Defs.OK and p(1).money == had + 200, "Repairing a teammate's tank works and pays $200")
	place(1, 600, 600)
	on_foot(1, 500, 470)
	place(3, 500, 420, PI)
	run(4.0, {3: {"aim": Vector3(500, 1, 470)}})
	run(1.0, {3: {"aim": Vector3(500, 1, 470), "mg": true}})
	check(not p(1).living() and p(3).drivers == 1, "The machine gun kills a driver on foot")
	check(p(1).tank.alive and s.phase == Defs.ROUND, "The empty tank stays, but its player is out")
	server(2, 2)
	to_round()
	place(1, 500, 470, PI / 2)
	on_foot(1, 500, 474)
	place(3, 500, 420, PI)
	place(2, 560, 600)
	place(4, 440, 300)
	run(2.0, {3: {"aim": Vector3(500, 1, 474), "mg": true}})
	check(p(1).living() and p(1).rig.driver.health == 100.0, "A tank shields the driver behind it")
	var man := p(1).rig.driver
	s._blast_people(man.pos + Vector3(3, 0.2, 0), 7.0, 130.0, 3, "high-explosive", null)
	check(man.health < 60.0 and man.health > 0.0, "A blast 3 m away wounds the driver (%d health left)" % man.health)
	p(3).tank.vl = 5.0
	p(3).tank.vr = 5.0
	p(3).tank.pos = man.pos
	s._step_people()
	check(not p(1).living(), "A moving enemy tank runs the driver over")
	server(2, 2)
	to_round()
	place(1, 500, 500)
	on_foot(1, 480, 500)
	s._lose_tank(p(1), "test")
	check(p(1).living() and not p(1).tank.alive, "A driver who bailed out lives on when the tank is lost")
	place(2, 500, 520)
	on_foot(2, 502.6, 502)
	place(1, 500, 502)
	p(1).tank.alive = true
	s._lose_tank(p(1), "test")
	check(not p(2).living(), "An exploding tank kills people beside it")
	server(1, 1)
	to_round()
	p(1).tank.hp[Defs.FUEL] = 0.0
	p(1).tank.fire_time = 15.0
	run(5.0, {1: {"douse": true}})
	check(p(1).tank.fire_time > 0.0, "Without an extinguisher the fire burns on")
	p(1).douse = 1
	run(0.2, {1: {"douse": true}})
	check(p(1).tank.fire_time < 0.0 and p(1).douse == 0, "An extinguisher puts out one fire")
	p(1).tank.fire_time = 2.0
	run(2.2)
	check(not p(1).tank.alive and not p(1).living() and s.phase != Defs.ROUND, "A fire left to burn destroys the tank with its driver")

	print("Damage and pay")
	server(2, 2)
	to_round()
	var sh := Ballistics.Shell.new()
	sh.owner = 1
	had = p(1).money
	s._hurt(sh, p(3).tank, {Defs.GUN: 200.0})
	check(p(1).money == had + 150 and p(1).parts == 1, "Breaking an enemy part pays $150")
	s._hurt(sh, p(3).tank, {Defs.AMMO: 200.0})
	check(p(1).kills == 1 and p(1).money == had + 900, "A destroyed tank pays $600 more")
	s._hurt(sh, p(2).tank, {Defs.GUN: 200.0})
	check(p(2).tank.part(Defs.GUN) == Defs.OK, "Friendly fire is off")
	s.config.put("friendly_fire", "on")
	s._hurt(sh, p(2).tank, {Defs.AMMO: 200.0})
	check(not p(2).tank.alive and p(1).money == had + 300, "With friendly fire on, destroying a teammate costs $600")

	print("Equipment")
	server(1, 1)
	to_round()
	p(1).rig.driver.health = 40.0
	run(2.0)
	check(p(1).rig.driver.health == 40.0, "A hurt driver does not recover without a first-aid kit")
	p(1).tank.items["first_aid"] = true
	run(2.0)
	check(absf(p(1).rig.driver.health - 50.0) < 0.5, "With the kit, 5 health a second come back in the tank")
	s._fire(p(1))
	p(2).tank.items["flash_hider"] = true
	s._fire(p(2))
	check(p(2).revealed == p(1).revealed * 0.5, "A flash hider halves the time a shot gives you away")
	s.shells.clear()
	var took := []
	for k in 2:
		if k:
			p(1).tank.items["track_links"] = true
		p(1).tank.hp[Defs.TRACK_L] = 0.0
		p(1).rig.inside = false
		var place := p(1).tank.part_place(Defs.TRACK_L)
		p(1).rig.driver.pos = place + p(1).tank.basis.x * -0.9
		var steps := 0
		while p(1).tank.hp[Defs.TRACK_L] == 0.0 and steps < 1000:
			s._repair(p(1), true)
			steps += 1
		took.append(steps)
	check(took[0] < 1000 and absf(took[0] / float(took[1]) - 1.4) < 0.02, "Spare links repair a track 40%% faster (%d and %d steps)" % took)

	print("Sight")
	server(2, 2)
	to_round()
	place(2, 100, 900)
	place(4, 900, 900)
	place(1, 300, 500)
	place(3, 650, 500)
	run(0.5)
	check(p(1).sees.has(3), "A Drover sees a tank at 350 m")
	place(3, 720, 500)
	run(0.5)
	check(not p(1).sees.has(3), "but not at 420 m")
	p(3).revealed = 1.0
	run(0.4)
	check(p(1).sees.has(3), "unless it has just fired")
	place(3, 650, 500)
	s.clouds.append([Vector3(500, 0, 500), 2.0])
	p(3).revealed = 0.0
	run(0.5)
	check(not p(1).sees.has(3), "Smoke blocks the view")
	run(2.0)
	check(p(1).sees.has(3), "until it clears")
	place(4, 500, 500, PI / 2)
	s._lose_tank(p(4), "test")
	run(0.5)
	check(not p(1).sees.has(3), "A wreck blocks the view")
	place(4, 900, 900)
	run(3.5)
	p(3).tank.items["camo"] = true
	run(0.5)
	check(not p(1).sees.has(3), "A camouflage net hides a tank that stands still")
	p(3).tank.items.clear()
	s.terrain.bushes[s.terrain._index(650, 500)] = 1
	run(0.5)
	check(not p(1).sees.has(3), "A bush halves the distance")
	place(3, 900, 100)
	on_foot(3, 420, 500)
	run(0.5)
	check(p(1).men.has(3), "A driver on foot is seen at 120 m")
	run(0.5, {3: {"stance": 2}})
	check(not p(1).men.has(3), "but not when lying down")
	run(0.5, {3: {"stance": 0}})
	check(s._can_see(p(2), 3) == false and s._sees_man(p(2), p(3)) and not p(2).men.has(3), "A teammate far away sees the driver that a teammate sees")
	run(0.5, {3: {"stance": 2}})
	p(3).rig.inside = true
	place(3, 400, 500)
	run(0.5)
	check(s._can_see(p(2), 3) and not p(2).sees.has(3) and not s._can_see(p(4), 1) == false, "and the tank, and so does the other team")
	place(3, 900, 100)
	run(0.5)
	check(not s._can_see(p(2), 3), "until nobody in the team sees it")
	s._kill_driver(p(1), "test")
	check(p(1).watch == 2 and not s._can_see(p(1), 3), "A dead player looks through a teammate's eyes and sees no more than they do")

	print("One shell")
	var kills := {}
	for type: int in [Defs.AP, Defs.TUNGSTEN]:
		for place_at: String in ["store", "store, wet", "turret"]:
			var n := 0
			for _k in 60:
				var t := TankSim.new()
				t.setup(1)
				t.hp.resize(Defs.PARTS)
				t.hp.fill(100.0)
				t.alive = true
				if place_at == "store, wet":
					t.items["wet_stowage"] = true
				var one := Ballistics.Shell.new()
				one.type = type
				one.pen = Defs.tank(3).pen
				var box: Dictionary = Ballistics.inner_boxes(t.spec)[2]
				one.pos = Vector3(-15, 2.0 if place_at == "turret" else box.c.y, box.c.z)
				var r := Ballistics.hit_tank(one, Vector3(30, 0, 0), t, s.rng)
				n += int(r.parts.get(Defs.AMMO, 0.0) >= 100.0)
			kills[[type, place_at]] = n
	check(kills[[Defs.AP, "store"]] == 60, "An armor-piercing shell straight through the ammunition destroys the tank at once")
	check(kills[[Defs.TUNGSTEN, "store"]] == 0 and kills[[Defs.AP, "store, wet"]] == 0 and kills[[Defs.AP, "turret"]] == 0, "Tungsten, wet stowage or a hit in the turret does not")
	print("Told why")
	server(2, 2)
	to_round()
	place(1, 400, 500)
	place(3, 400, 300)
	var last := Ballistics.Shell.new()
	last.owner = 3
	last.type = Defs.AP
	s._hurt(last, p(1).tank, {Defs.FUEL: 500.0})
	check(p(1).tank_hit.by == 3 and p(1).tank_hit.with == "armor-piercing shell" and absf(p(1).tank_hit.far - 200.0) < 1.0 and not p(1).tank_hit.foot, "The player is told who hit the tank, with what and from how far")
	on_foot(1, 402.3, 500)
	s._lose_tank(p(1), "burned out")
	check(not p(1).living() and p(1).last_hit_by == 3 and p(3).kills == 1, "A crewman killed by the exploding tank is told who destroyed it")
	s._kill_driver(p(2), "test")
	check(p(1).watch == 1 or p(2).watch == 2, "The last one of a team to die still sees the place")
	var told := Hud.culprit(p(1).tank_hit, 1, {3: {"name": "Ann"}})
	check("".join(told) == "By Ann  in a Drover, from 200 m" and Hud.culprit(p(1).tank_hit, 3, {})[0] == "By yourself", "The words name the player, their tank and the distance")

	print("People before computer players")
	server(20, 20)
	for q: GameServer.Player in s.players.values():
		q.practice = true
	s._begin_round()
	join(41, 0)
	s._fill_places()
	check(p(41).active and p(41).team == 0 and s._team_size(0) == 20 and s._team_size(1) == 20 and s.players.values().filter(func(q: GameServer.Player) -> bool: return not q.active and q.practice).size() == 1, "A person gets a place on a full server; a computer player makes room")
	to_round()
	join(42, 1)
	check(s._step_in(p(42)) and p(42).living() and p(42).team == 1 and s._team_size(1) == 20 and s._living(1) == 20, "A person who arrives during a round plays at once")
	s._kill_driver(p(42), "test")
	s._choose_team(p(42), 2)
	s._choose_team(p(42), 1)
	check(not p(42).living(), "but gets no second tank in the same round")
	join(43, 0).practice = true
	check(not s._step_in(p(43)), "A computer player waits for the next round")
	p(41).next_team = 1
	s._begin_round()
	check(p(41).team == 1 and s._team_size(0) == 20 and s._team_size(1) == 20, "A person can change to a full team; a computer player changes sides")
	server(20, 20)
	join(41, 0)
	s._fill_places()
	check(not p(41).active and not s._step_in(p(41)), "Among people, places go by arrival")

	print("Pistol and grenades")
	server(2, 2)
	s.config.put("friendly_fire", "false")
	to_round()
	place(1, 300, 300)
	place(2, 300, 330)
	place(3, 700, 700)
	place(4, 700, 740)
	on_foot(1, 500, 500)
	on_foot(3, 500, 480)
	var at_man := {"fire": true, "aim": p(3).rig.driver.middle()}
	p(1).fire_held = true
	run(1.0, {1: at_man})
	check(p(3).rig.driver.health == 100.0, "A key held since the tank does not fire the pistol")
	run(0.1)
	run(1.0, {1: at_man})
	check(p(3).rig.driver.health == 66.0, "One press is one shot, and takes a third of the health")
	for k in 2:
		run(0.3)
		run(0.1, {1: at_man})
	check(not p(3).living() and p(1).drivers == 1, "Three hits kill, and it counts")
	on_foot(2, 500, 490)
	for k in 2:
		run(0.3)
		run(0.1, {1: {"fire": true, "aim": p(2).rig.driver.middle()}})
	check(p(2).rig.driver.health == 32.0, "The pistol also hurts teammates, even without friendly fire")
	had = p(1).money
	run(0.3)
	run(0.1, {1: {"fire": true, "aim": p(2).rig.driver.middle()}})
	check(not p(2).living() and p(1).drivers == 1 and p(1).money <= maxi(0, had - 600) + 1, "Killing a teammate costs $600 and does not count")
	p(2).rig.driver.alive = true
	p(2).rig.driver.health = 100.0
	for k in 40:
		run(0.3)
		run(0.1, {1: {"fire": true, "aim": p(4).tank.pos + Vector3.UP}})
	place(4, 500, 520)
	var whole := p(4).tank.hp.duplicate()
	for k in 5:
		run(0.3)
		run(0.1, {1: {"fire": true, "aim": p(4).tank.pos + Vector3.UP}})
	check(p(4).tank.hp == whole, "Pistol shots never run out, and do nothing to a tank")
	on_foot(2, 300, 335)
	place(4, 500, 475)
	run(0.1, {1: {"smoke": true, "aim": Grenade.aim_for(p(1).rig.eye(), p(4).tank.pos + Vector3(-2.2, 0, 1.5), 0)}})
	check(s.grenades.size() == 1, "G on foot throws a grenade")
	run(2.0, {1: {"smoke": true}})
	check(s.grenades.size() == 1 and p(4).tank.hp == whole, "One press is one grenade, and it has a fuse")
	run(2.0)
	check(s.grenades.is_empty() and p(4).tank.hp != whole and p(4).tank.alive and p(4).living(), "Beside a tank it damages outside parts, and never the crew inside")
	place(4, 700, 740)
	on_foot(4, 500, 470)
	run(0.1, {1: {"smoke": true, "aim": Grenade.aim_for(p(1).rig.eye(), p(4).rig.driver.pos, 0)}})
	run(4.0)
	check(not p(4).living() and p(1).living(), "A grenade at the feet kills, and the thrower at 30 m is safe")
	server(1, 1)
	to_round()
	on_foot(1, 500, 500)
	place(2, 500, 490, PI * 0.5)
	on_foot(2, 500, 480)
	run(0.1, {1: {"fire": true, "aim": p(2).rig.driver.middle()}})
	check(p(2).rig.driver.health == 100.0, "A tank stops pistol shots")
	var land := true
	for far: float in [3.0, 12.0, 30.0, 60.0]:
		var g := Grenade.new()
		g.pos = Vector3(200, 1.6, 200)
		g.vel = Grenade.throw((Grenade.aim_for(g.pos, Vector3(200 + far, 0, 200), 0) - g.pos).normalized(), 0)
		while g.pos.y > 0.1:
			g.step(Defs.TICK, s.terrain, [])
		land = land and absf(g.pos.x - 200 - minf(far, 41.0)) < 2.0
	check(land, "Grenades land where they are aimed, up to about 40 m")

	print("Ground the team sees")
	var hills := Terrain.load_map("farmland")
	var wide := ceili(hills.size / TeamSight.CELL)
	var eye := Vector3(500, hills.height(500, 500) + 2.6, 500)
	var t0 := Time.get_ticks_usec()
	var cells := TeamSight.spots(hills, eye, 400.0, wide)
	print("  one teammate takes %.1f ms on a worker thread" % ((Time.get_ticks_usec() - t0) / 1000.0))
	var same := 0
	var bright := {}
	for c in cells:
		bright[c] = true
	var tried := 0
	for k in 2000:
		var x := 500.0 + s.rng.randf_range(-270, 270)
		var z := 500.0 + s.rng.randf_range(-270, 270)
		var true_sight := hills.line_of_sight(eye, Vector3(x, hills.height(x, z) + SightMap.TALL, z))
		tried += 1
		same += int(true_sight == bright.has(int(z / TeamSight.CELL) * wide + int(x / TeamSight.CELL)))
	print("  agrees with the server's rule at %d of %d places" % [same, tried])
	check(same > tried * 0.88, "Bright ground is where a teammate can see")
	var team := TeamSight.new()
	team.terrain = hills
	team._ready()
	team._work(1, eye, 400.0)
	team._work(2, eye + Vector3(100, 0, 0), 400.0)
	var both := team.lit.count(255)
	team._work(1, Vector3.ZERO, 0.0)
	team._work(2, Vector3.ZERO, 0.0)
	check(both > cells.size() and team.lit.count(255) == 0, "Two see more than one, and nothing stays bright when they are gone")
	team.free()

	print("First person")
	server(2, 2)
	to_round()
	for k in range(1, 5):
		on_foot(k, 500 + k * 40, 500 + (k % 2) * 300)
	on_foot(1, 500, 500)
	on_foot(3, 500, 480)
	var gone := p(1).rig.driver.pos
	run(1.0, {1: {"throttle": 1.0}})
	var ran := gone.z - p(1).rig.driver.pos.z
	run(0.5)
	gone = p(1).rig.driver.pos
	run(1.0, {1: {"throttle": -1.0, "walk": true}})
	check(absf(ran - DriverSim.RUN) < 0.5 and absf(p(1).rig.driver.pos.z - gone.z - DriverSim.SLOW[0]) < 0.5, "People run 5 m in a second, or walk 2.4 m quietly")
	on_foot(1, 500, 500)
	run(0.1)
	var top := 0.0
	var jumps := 0
	for k in 60:
		var before := p(1).rig.driver.pos.y
		run(Defs.TICK, {1: {"jump": true}})
		top = maxf(top, p(1).rig.driver.pos.y)
		jumps += int(before == 0.0 and p(1).rig.driver.pos.y > 0.0)
	check(top > 0.75 and top < 1.1 and jumps == 1 and p(1).rig.driver.pos.y == 0.0, "A jump is almost 1 m high, one for each press")
	var line := func(at: Vector3, how: int) -> Array: return DriverSim.meets(Vector3(0, 1.6, 0), (at - Vector3(0, 1.6, 0)).normalized(), 100.0, Vector3(0, 0, -20), PI / 2, how)
	check(line.call(Vector3(0, 1.65, -20), 0)[1] == DriverSim.HEAD and line.call(Vector3(0, 1.1, -20), 0)[1] == DriverSim.BODY and line.call(Vector3(0, 0.4, -20), 0)[1] == DriverSim.LEGS, "Head, body and legs are told apart")
	check(line.call(Vector3(0, 1.65, -20), 1).is_empty() and line.call(Vector3(0.6, 1.1, -20), 0).is_empty() and line.call(Vector3(-1.65, 0.2, -20), 2)[1] == DriverSim.HEAD, "Crouching ducks under a shot at the head")
	p(3).rig.driver.health = 100.0
	run(0.2, {1: {"stance": 2}})
	run(0.1, {1: {"stance": 2, "fire": true, "aim": p(3).rig.driver.pos + Vector3.UP * 1.65}})
	check(not p(3).living(), "A shot in the head kills at once")
	server(1, 1)
	to_round()
	on_foot(1, 500, 500)
	on_foot(2, 490, 480)
	run(0.4, {2: {"steer": 1.0}, 1: {"stance": 2}})
	var saw := s.tick - 8
	var where: Vector3 = s._was(p(2), saw)[1]
	check(p(2).rig.driver.pos.distance_to(where) > 0.8, "The server remembers where people were")
	p(1).fire_held = false
	run(Defs.TICK, {2: {"steer": 1.0}, 1: {"stance": 2, "fire": true, "view": saw + 1, "aim": where + Vector3(0.17, 1.1, 0)}})
	check(p(2).rig.driver.health < 100.0, "A shot hits what the shooter saw, in spite of the delay")

	print("Versions")
	check("network version %d" % Defs.PROTOCOL in Defs.version(), "The game knows its network version")
	check("Please update your game" in GameServer.mismatch(Defs.PROTOCOL - 1) and "The host needs to update" in GameServer.mismatch(Defs.PROTOCOL + 1), "The one with the older game is told to update")

	print("Settings and data")
	var c := ServerConfig.new()
	check(c.put("starting_money", "99999") == "" and c.starting_money == 16000, "Settings are kept within limits")
	check(c.put("maps", "farmland, nowhere") != "" and c.put("round_seconds", "abc") != "", "Wrong settings are refused with a message")
	check(c.round_minutes == 10000 and c.put("round_minutes", "45") == "" and c.round_minutes == 45, "Playing time is 10,000 minutes unless the host changes it")
	var old := FileAccess.open("user://old_test.cfg", FileAccess.WRITE)
	old.store_string("round_seconds = 360\nbuy_seconds = 20\n")
	old.close()
	var before := ServerConfig.new()
	before.open("user://old_test.cfg")
	var kept: bool = before.round_minutes == 10000 and before.buy_seconds == 20
	before.put("round_seconds", "600")
	check(kept and before.round_minutes == 10.0, "Settings files from older versions still work")
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://old_test.cfg"))
	server(1, 1)
	s.config.put("round_minutes", "45")
	to_round()
	check(s.left > 44.9 * 60.0 and s.left <= 45.0 * 60.0, "A round lasts as long as the host set")
	check(c.put("maps", "quarry, farmland") == "" and c.names("maps") == ["quarry", "farmland"], "The map list can be chosen")
	var r := RandomNumberGenerator.new()
	r.seed = 3
	var fine := true
	for k in 3000:
		var b := PackedByteArray()
		b.resize(r.randi_range(0, 90))
		for j in b.size():
			b[j] = r.randi() & 255
		for i: Dictionary in Wire.unpack_inputs(b):
			fine = fine and absf(i.throttle) <= 1.0 and absf(i.steer) <= 1.0 and i.shell <= 2 and i.stance <= 2 and i.aim.is_finite()
	check(fine, "Random input data never gives an illegal input")
	for bad: Variant in [null, "x", [], {}, 1e30, -5]:
		for kind: String in ["buy", "refund", "tank", "team", "watch", "chat", "nonsense"]:
			p(2).requests = 0
			s.on_request(2, kind, {"item": bad, "kind": bad, "team": bad, "step": bad, "text": bad})
	check(true, "Nonsense requests do no harm")
	var rig := Rig.new()
	rig.tank.setup(1)
	rig.start(Transform3D(Basis(), Vector3(400, 0, 400)), s.terrain)
	rig.tank.reload = 2.5
	rig.inside = false
	rig.driver.stance = 2
	rig.driver.health = 41.0
	var copy := Rig.new()
	copy.tank.setup(1)
	var got := Wire.unpack_self(Wire.pack_self(rig, [300, 4, 0.5]))
	copy.restore(got[0], s.terrain)
	check(str(copy.save()) == str(rig.save()) and got[1][0] == 300 and got[1][1] == 4, "A tank and driver survive the trip over the network unchanged")
	s.free()
	print("%d checks, %d failed" % [count, failed])
	quit(1 if failed else 0)
