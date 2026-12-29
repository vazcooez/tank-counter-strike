class_name GameServer
extends Node
## The authority: runs every tank, driver and shell, the rounds and the money,
## and tells each player only what they may know.

const RESPAWN_S := 6.0             # only in the warm-up before a match
const VISION_TICKS := 10
const REVEAL_S := 3.0
const REJOIN_MS := 180000
const PISTOL_TICKS := 5             # shortest time between two pistol shots
const TRAIL := 16                   # how many steps back a shot is judged at most
const GRENADE_TICKS := 45           # and between two grenades
const MONEY_CAP := 16000
const PAY := {"win": 3000, "lose": 2000, "tank": 600, "driver": 400, "part": 150, "repair": 200, "friend": -600}

class Player:
	var peer: int
	var link: ENetPacketPeer
	var rig := Rig.new()
	var tank: TankSim              # rig.tank
	var name := ""
	var id := 0
	var team := 0
	var next_team := 0
	var key := ""
	var active := false            # has one of the fighting places
	var practice := false          # a computer player beside someone who hosts
	var spectator := false         # chose to watch
	var fought := false            # had a tank in this round already, so no second one
	var kind := 0                  # class for the next spawn
	var queue: Array = []
	var last_seq := 0
	var acked := 0
	var budget := 0
	var idle := 0
	var respawn_in := 0.0
	var revealed := 0.0
	var mg_shown := 0
	var fire_held := false         # one pistol shot for each press of the key
	var throw_held := false
	var pistol_wait := 0
	var throw_wait := 0
	var heat := 0.0                # how much the last shots have shaken the aim
	var trail: Array = []          # where this person was in the last half second: [tick, pos, yaw, stance]
	var loud := 0                  # steps for which a shot gives the person away
	var sees: Dictionary = {}      # id of an enemy whose tank is seen -> true
	var men: Dictionary = {}       # id of an enemy whose driver is seen -> true
	var watch := 0                 # id of the teammate a dead player looks through
	var work: Array = []           # repair under way: [tank id, part, progress]
	var money := 0
	var smoke := 0
	var douse := 0
	var bought: Array = []         # this buy phase, for refunds
	var kills := 0
	var drivers := 0
	var parts := 0
	var repairs := 0
	var losses := 0
	var last_hit_by := 0           # who last hurt the crewman on foot
	var tank_hit := {}             # who last damaged the tank, and with what, see _blame
	var messages := 0
	var requests := 0
	var admin := false
	var tries := 0
	var last := Wire.blank_input()

	func _init() -> void:
		tank = rig.tank

	func online() -> bool:
		return link != null and link.get_state() == ENetPacketPeer.STATE_CONNECTED

	func living() -> bool:
		return active and rig.driver.alive

var net: Net
var terrain: Terrain
var config := ServerConfig.new()
var players: Dictionary = {}       # peer -> Player
var by_id: Dictionary = {}
var tanks: Array = []              # everything solid: tanks and wrecks
var shells: Array = []
var grenades: Array = []
var team_sees: Array[Dictionary] = [{}, {}]      # what anyone in the team sees, everyone in the team sees: enemy tanks
var team_men: Array[Dictionary] = [{}, {}]       # and enemies on foot
var clouds: Array = []             # [pos, seconds left]
var away: Dictionary = {}          # key -> what a player who dropped out keeps
var banned: Dictionary = {}        # address -> true
var hosted := false                # started from the game: stop when everyone is gone, even if that game crashed
var empty_for := 0.0
var rng := RandomNumberGenerator.new()
var tick := 0
var next_id := 1
var next_shell := 1
var peer: ENetMultiplayerPeer
var lan: PacketPeerUDP
var busy_us := 0
var busy_max := 0
var sent_bytes := 0
var load_text := ""
var roster_dirty := false

var phase := Defs.WARMUP
var left := 0.0
var number := 0
var wins := [0, 0]
var results: Array = []
var swapped := false
var next_map := ""

func start(n: Net, map_slug: String) -> Error:
	net = n
	net.host = self
	rng.randomize()
	Defs.sight_scale = config.sight_multiplier
	terrain = Terrain.load_map(map_slug)
	peer = ENetMultiplayerPeer.new()
	var err := peer.create_server(config.port, 256, 4)
	if err != OK:
		return err
	net.multiplayer.multiplayer_peer = peer
	net.multiplayer.server_relay = false
	net.multiplayer.peer_disconnected.connect(_on_left)
	net.multiplayer.peer_connected.connect(_on_connected)
	lan = PacketPeerUDP.new()
	if lan.bind(Defs.LAN_PORT) != OK:
		lan = null                     # another server on this PC answers searches already
	print("Server ready: map %s, port %d" % [map_slug, config.port])
	return OK

# --- players coming and going -----------------------------------------------------

func _on_connected(id: int) -> void:
	var link := peer.get_peer(id)
	if link and banned.has(link.get_remote_address()):
		_refuse(id, "You are banned from this server.")
		return
	await get_tree().create_timer(8.0).timeout
	if not players.has(id) and id in net.multiplayer.get_peers():
		peer.disconnect_peer(id)       # connected but never said hello

func _refuse(id: int, why: String) -> void:
	net.refused.rpc_id(id, why)
	get_tree().create_timer(1.0).timeout.connect(func() -> void:
		if id in net.multiplayer.get_peers():
			peer.disconnect_peer(id))

func _on_left(id: int) -> void:
	if not players.has(id):
		return
	var p: Player = players[id]
	print("%s left" % p.name)
	if p.key != "":
		away[p.key] = {"out": p.fought and not p.living(), "until": Time.get_ticks_msec() + REJOIN_MS, "team": p.next_team, "money": p.money + _refundable(p), "kills": p.kills, "drivers": p.drivers, "parts": p.parts, "repairs": p.repairs, "losses": p.losses}
	players.erase(id)
	tanks.erase(p.tank)
	by_id.erase(p.id)
	_say_all("%s left." % p.name)
	if phase == Defs.WARMUP or phase == Defs.BUY:
		_fill_places()
	roster_dirty = true

func on_hello(id: int, protocol: int, info: Dictionary) -> void:
	if players.has(id):
		return
	if protocol != Defs.PROTOCOL:
		_refuse(id, mismatch(protocol))
		return
	if config.password != "" and str(info.get("password", "")).left(100) != config.password:
		_refuse(id, "This server needs a password, and the one you gave is not right.")
		return
	var p := Player.new()
	p.peer = id
	p.link = peer.get_peer(id)
	p.id = next_id
	next_id = next_id % 65000 + 1
	while by_id.has(next_id):
		next_id = next_id % 65000 + 1
	p.tank.id = p.id
	var clean := ""
	for c in str(info.get("name", "")).left(20):
		if c.unicode_at(0) >= 32 and c != "[" and c != "]":
			clean += c
	p.name = clean.strip_edges() if clean.strip_edges() != "" else "Player %d" % p.id
	p.key = str(info.get("key", "")).left(64)
	p.practice = is_same(info.get("practice"), true)
	for q: Player in players.values():
		if q.key == p.key:
			p.key = ""                 # two copies of the game on one PC
	var team := _whole(info.get("team"), 0)
	p.spectator = team == 2
	p.team = clampi(team, 0, 1)
	p.next_team = p.team
	p.kind = _allowed(_whole(info.get("kind"), 1))
	p.money = config.starting_money
	var back := false
	if away.has(p.key) and away[p.key].until > Time.get_ticks_msec():
		var kept: Dictionary = away[p.key]
		back = true
		p.team = kept.team
		p.next_team = kept.team
		p.money = kept.money
		p.fought = kept.out
		for k: String in ["kills", "drivers", "parts", "repairs", "losses"]:
			p.set(k, kept[k])
	away.erase(p.key)
	p.tank.setup(p.kind)
	players[id] = p
	by_id[p.id] = p
	net.welcome.rpc_id(id, _welcome(p))
	if phase == Defs.WARMUP or phase == Defs.BUY:
		_fill_places()
	elif not p.spectator and not _step_in(p):
		_tell(p, "A round is under way. You join at the next buy phase.")
	_send_roster()
	_send_round(p)
	_send_own(p)
	_say_all("%s %s." % [p.name, "is back" if back else "joined"])
	print("%s %s %s in a %s, money %d" % [p.name, "rejoined" if back else "joined", "to watch" if p.spectator else Defs.TEAMS[p.team], Defs.tank(p.kind).name, p.money])

static func mismatch(theirs: int) -> String:
	return "Your game has network version %d, but this server has %d (%s). %s" % [theirs, Defs.PROTOCOL, Defs.version().get_slice(",", 0),
		"Please update your game." if theirs < Defs.PROTOCOL else "The host needs to update the game."]

func _welcome(p: Player) -> Dictionary:
	return {"id": p.id, "map": terrain.slug, "server": config.name, "sight": config.sight_multiplier, "tanks": config.names("tanks"), "buy": config.buy_seconds}

static func _whole(v: Variant, other: int) -> int:
	return int(v) if (v is int or v is float) else other

func _allowed(kind: int) -> int:
	kind = clampi(kind, 0, Defs.TANK_IDS.size() - 1)
	var ok: Array = config.names("tanks")
	return kind if Defs.TANK_IDS[kind] in ok else Defs.TANK_IDS.find(ok[0])

## Everyone who can still be sent something (a player may be halfway through leaving).
func _reachable() -> Array:
	return players.values().filter(func(p: Player) -> bool: return p.online())

func _team_size(team: int) -> int:
	return players.values().filter(func(p: Player) -> bool: return p.active and p.team == team).size()

func _seats() -> int:
	return maxi(1, int(config.active_players) / 2)

## Everyone, real people before computer players, each in order of arrival.
func _people_first() -> Array:
	var all := players.values()
	return all.filter(func(p: Player) -> bool: return not p.practice) + all.filter(func(p: Player) -> bool: return p.practice)

## A computer player of this team that can make room for a person: the last one to arrive.
func _stand_in(team: int, must_live := false) -> Player:
	var found: Player = null
	for p: Player in players.values():
		if p.practice and p.active and p.team == team and (not must_live or p.living()):
			found = p
	return found

func _bench(p: Player) -> void:
	p.active = false
	tanks.erase(p.tank)
	p.tank.present = false
	p.tank.alive = false
	p.rig.driver.alive = false
	roster_dirty = true

## Someone who arrives in the middle of a round takes over from a computer player at once.
func _step_in(p: Player) -> bool:
	if p.practice or p.fought or p.active or phase != Defs.ROUND:
		return false
	var other := _stand_in(p.team, true)
	if other == null:
		other = _stand_in(1 - p.team, true)
	if other == null:
		return false
	_bench(other)
	p.team = other.team
	p.next_team = p.team
	p.active = true
	_spawn(p)
	_send_own(p)
	_tell(p, "You take the place of %s." % other.name)
	return true

## Give free places to waiting players. Computer players make room for people.
func _fill_places() -> void:
	for p: Player in _people_first():
		if p.active or p.spectator:
			continue
		var mine := _team_size(p.team)
		var other := _team_size(1 - p.team)
		if not p.practice and (mine >= _seats() or (config.team_balance and mine >= other + 2)):
			var out := _stand_in(p.team)
			if out == null and mine >= _seats() and other >= _seats():
				out = _stand_in(1 - p.team)
			if out:
				_bench(out)
				p.team = out.team
				mine = _team_size(p.team)
				other = _team_size(1 - p.team)
				if mine < _seats():
					_take_place(p)
					continue
		if mine >= _seats() and other >= _seats():
			continue
		if mine >= _seats() or (config.team_balance and mine >= other + 2):
			p.team = 1 - p.team
			_tell(p, "That team is full, so you joined %s." % Defs.TEAMS[p.team])
		_take_place(p)
	roster_dirty = true

func _take_place(p: Player) -> void:
	p.next_team = p.team
	p.active = true
	_spawn(p)
	_send_own(p)

func _apply_team_changes() -> void:
	for p: Player in players.values():
		if p.active and p.next_team != p.team:
			if _team_size(p.next_team) >= _seats() or (config.team_balance and _team_size(p.next_team) >= _team_size(p.team) + 1):
				var swap := _stand_in(p.next_team) if not p.practice else null
				if swap:                   # a computer player changes sides instead
					swap.team = p.team
					swap.next_team = p.team
					p.team = p.next_team
					continue
				p.next_team = p.team
				_tell(p, "The other team is full, so you stay.")
			else:
				p.team = p.next_team

func side(team: int) -> int:
	return 1 - team if swapped else team

func _spawn(p: Player) -> void:
	if not p.tank in tanks:
		tanks.append(p.tank)
	p.tank.present = false
	p.tank.team = p.team
	p.tank.name = p.name
	if p.tank.kind != p.kind or p.tank.spec.is_empty():
		_strip(p)
		p.tank.setup(p.kind)
	var place := terrain.spawn(side(p.team), 0)
	for s in 20:
		place = terrain.spawn(side(p.team), s)
		var clear := true
		for t: TankSim in tanks:
			if t.present and t.pos.distance_to(place.origin) < 9.0:
				clear = false
				break
		if clear:
			break
	p.rig.start(place, terrain)
	p.fought = true
	p.queue.clear()
	p.respawn_in = 0.0
	p.last_hit_by = 0
	p.tank_hit = {}
	p.work = []
	p.watch = 0
	p.sees.clear()
	p.men.clear()
	for q: Player in players.values():
		q.sees.erase(p.id)
		q.men.erase(p.id)
	for t in 2:
		team_sees[t].erase(p.id)
		team_men[t].erase(p.id)
	_hold(p)
	roster_dirty = true

## Keep tanks in their zone, guns safe, during the buy phase.
func _hold(p: Player) -> void:
	p.rig.safe = phase == Defs.BUY
	var c: Array = terrain.info.spawns["red" if side(p.team) == 0 else "blue"]
	p.tank.hold = Vector3(c[0], c[1], Defs.ZONE_R) if phase == Defs.BUY else Vector3.ZERO

## Back to a standard tank without upgrades.
func _strip(p: Player) -> void:
	p.tank.items = {}
	p.tank.shells = PackedInt32Array([0, 0, 0])
	p.smoke = 0
	p.douse = 0
	p.bought.clear()

# --- requests ---------------------------------------------------------------------

func on_input(id: int, data: PackedByteArray) -> void:
	var p: Player = players.get(id)
	if p == null:
		return
	p.messages += 1
	if p.messages > 90:                 # three times the normal rate
		return
	for i: Dictionary in Wire.unpack_inputs(data):
		if i.seq > p.last_seq and i.seq < p.last_seq + 100000:
			p.last_seq = i.seq
			p.queue.append(i)
	while p.queue.size() > 12:
		p.queue.pop_front()

func on_request(id: int, kind: String, data: Dictionary) -> void:
	var p: Player = players.get(id)
	if p == null:
		return
	p.requests += 1
	if p.requests > 20:
		return
	match kind:
		"buy":
			_buy(p, str(data.get("item", "")))
		"refund":
			_refund(p, str(data.get("item", "")))
		"tank":
			_choose_tank(p, _whole(data.get("kind"), p.kind))
		"team":
			_choose_team(p, _whole(data.get("team"), p.team))
		"watch":
			_next_watch(p, 1 if _whole(data.get("step"), 1) >= 0 else -1)
		"give_up":
			if phase == Defs.WARMUP and p.living():
				_lose_tank(p, "abandoned")
				_kill_driver(p, "")
		"chat":
			_chat(p, str(data.get("text", "")).strip_edges().left(120), is_same(data.get("team"), true))

func _choose_tank(p: Player, kind: int) -> void:
	kind = _allowed(kind)
	if kind == p.kind:
		return
	p.kind = kind
	if p.active and phase == Defs.BUY and p.living():
		p.money += _refundable(p)
		p.bought.clear()
		_strip(p)
		_spawn(p)
	elif p.active and phase == Defs.WARMUP and p.living():
		_strip(p)
		_spawn(p)
	else:
		_tell(p, "You get the %s in the next round." % Defs.tank(kind).name)
	_send_own(p)
	roster_dirty = true

func _choose_team(p: Player, team: int) -> void:
	if team == 2:
		if p.spectator:
			return
		p.spectator = true
		p.active = false
		tanks.erase(p.tank)
		p.tank.present = false
		p.tank.alive = false
		p.rig.driver.alive = false
		_check_round()
	else:
		team = clampi(team, 0, 1)
		p.next_team = team
		if p.spectator:
			p.spectator = false
			p.team = team
			if phase == Defs.WARMUP or phase == Defs.BUY:
				_fill_places()
			else:
				_step_in(p)
		elif not p.active:
			p.team = team
		elif phase == Defs.WARMUP and team != p.team:
			_apply_team_changes()
			_strip(p)
			_spawn(p)
		elif team != p.team:
			_tell(p, "You change to %s in the next round, if there is room." % Defs.TEAMS[team])
	roster_dirty = true

func _chat(p: Player, text: String, team_only: bool) -> void:
	if text == "":
		return
	if text.begins_with("/"):
		_command(p, text)
		return
	for q: Player in _reachable():
		if not team_only or (q.team == p.team and q.spectator == p.spectator):
			net.event.rpc_id(q.peer, "chat", {"name": p.name, "team": 2 if p.spectator else p.team, "text": text, "only": team_only})

func _command(p: Player, text: String) -> void:
	var word := text.get_slice(" ", 0).to_lower()
	var rest := text.substr(word.length()).strip_edges()
	if word == "/login":
		p.tries += 1
		if config.admin_password != "" and rest == config.admin_password and p.tries <= 5:
			p.admin = true
			p.tries = 0
			_tell(p, "You are the admin. Type /status, /map or /restart in the chat.")
		else:
			_tell(p, "Wrong password.")
		return
	if not p.admin:
		_tell(p, "Only the admin can do that. Use /login password")
		return
	print("admin %s: %s" % [p.name, text])
	match word:
		"/status":
			_tell(p, "%d players, map %s, round %d. %s" % [players.size(), terrain.slug, number, load_text])
		"/kick", "/ban":
			for q: Player in players.values():
				if q.name.to_lower() == rest.to_lower():
					if word == "/ban":
						banned[q.link.get_remote_address()] = true
					q.key = ""
					_refuse(q.peer, "You were %s by the admin." % ("banned" if word == "/ban" else "removed"))
					return
			_tell(p, "No player has that name.")
		"/map":
			if rest in Defs.MAPS:
				_change_map(rest)
			else:
				_tell(p, "Maps: " + ", ".join(Defs.MAPS))
		"/restart":
			_begin_match()
		"/say":
			_say_all("Server: " + rest.left(120))
		"/set":
			var wrong := config.put(rest.get_slice(" ", 0), rest.substr(rest.get_slice(" ", 0).length()))
			_tell(p, wrong if wrong else "Set. Most settings count from the next round.")
		_:
			_tell(p, "Commands: /status /kick name /ban name /map name /restart /set setting value /say text")

func _tell(p: Player, text: String) -> void:
	if p.online():
		net.event.rpc_id(p.peer, "notice", {"text": text})

func _to(p: Player, kind: String, data: Dictionary) -> void:
	if p.online():
		net.event.rpc_id(p.peer, kind, data)

func _say_all(text: String) -> void:
	for q: Player in _reachable():
		net.event.rpc_id(q.peer, "notice", {"text": text})

# --- money and shop ---------------------------------------------------------------

func _pay(p: Player, amount: int, why: String) -> void:
	if not config.earn_money or phase == Defs.WARMUP:
		return
	p.money = clampi(p.money + amount, 0, MONEY_CAP)
	_send_own(p)
	if why:
		_to(p, "pay", {"amount": amount, "why": why})
	roster_dirty = true

func _refundable(p: Player) -> int:
	var sum := 0
	for item: String in p.bought:
		sum += int(Defs.items()[item].price)
	return sum

func _shop_open(p: Player) -> bool:
	return p.living() and p.rig.inside and phase == Defs.BUY

func _buy(p: Player, item: String) -> void:
	if not Defs.items().has(item) or not _shop_open(p):
		return
	var d: Dictionary = Defs.items()[item]
	if p.money < d.price:
		_tell(p, "Not enough money.")
		return
	if d.has("shell"):
		if p.tank.room_for_shells() < d.count:
			_tell(p, "Your tank cannot carry more shells.")
			return
		p.tank.shells[int(d.shell)] += int(d.count)
	elif d.has("uses"):
		if (p.smoke if item == "smoke" else p.douse) > 0:
			return
		p.set("smoke" if item == "smoke" else "douse", int(d.uses))
	else:
		if p.tank.items.has(item):
			return
		p.tank.items[item] = true
		p.tank.fit()
	p.money -= int(d.price)
	p.bought.append(item)
	_send_own(p)
	roster_dirty = true

func _refund(p: Player, item: String) -> void:
	if not item in p.bought or not _shop_open(p):
		return
	var d: Dictionary = Defs.items()[item]
	if d.has("shell"):
		p.tank.shells[int(d.shell)] = maxi(0, p.tank.shells[int(d.shell)] - int(d.count))
		if p.tank.shells[p.tank.shell_type] == 0:
			p.tank.shell_type = Defs.AP
	elif d.has("uses"):
		p.set("smoke" if item == "smoke" else "douse", 0)
	else:
		p.tank.items.erase(item)
		p.tank.fit()
	p.bought.erase(item)
	p.money = mini(MONEY_CAP, p.money + int(d.price))
	_send_own(p)
	roster_dirty = true

## Everything only this player may know about themselves.
func _send_own(p: Player) -> void:
	if p.online():
		net.event.rpc_id(p.peer, "own", {"money": p.money, "items": p.tank.items.keys(), "bought": p.bought, "smoke": p.smoke, "douse": p.douse, "kind": p.kind, "active": p.active})

# --- rounds -----------------------------------------------------------------------

func _living(team: int) -> int:
	return players.values().filter(func(p: Player) -> bool: return p.team == team and p.living()).size()

func _step_match() -> void:
	left -= Defs.TICK
	match phase:
		Defs.WARMUP:
			if tick % 30 == 0 and _team_size(0) > 0 and _team_size(1) > 0:
				if left < -5.0:                 # a moment for others to arrive
					_begin_match()
			elif tick % 30 == 0:
				left = 0.0
		Defs.BUY:
			if left <= 0.0:
				phase = Defs.ROUND
				left = config.round_minutes * 60.0
				for p: Player in players.values():
					p.bought.clear()
					_hold(p)
					_send_own(p)
				_send_round_all()
				_check_round()
		Defs.ROUND:
			if left <= 0.0:
				var a := _living(0)
				var b := _living(1)
				_end_round(-1 if a == b else (0 if a > b else 1), "Time is up")
		Defs.ROUND_END:
			if left <= 0.0:
				if wins.max() >= config.wins_needed or number >= config.max_rounds:
					phase = Defs.MATCH_END
					left = 15.0
					_send_round_all()
					print("Match over: Red %d, Blue %d" % wins)
				else:
					_begin_round()
		Defs.MATCH_END:
			if left <= 0.0:
				var maps := config.names("maps")
				_change_map(maps[(maps.find(terrain.slug) + 1) % maps.size()])

func _begin_match() -> void:
	config.reload()
	number = 0
	wins = [0, 0]
	results.clear()
	swapped = false
	for p: Player in players.values():
		_strip(p)
		p.tank.fit()
		p.money = config.starting_money
		p.kills = 0
		p.drivers = 0
		p.parts = 0
		p.repairs = 0
		p.losses = 0
		p.rig.driver.alive = false
	away.clear()
	_begin_round()

func _begin_round() -> void:
	number += 1
	if number == 7:
		swapped = true
		_say_all("The teams change sides.")
	phase = Defs.BUY
	left = config.buy_seconds
	shells.clear()
	grenades.clear()
	clouds.clear()
	Defs.sight_scale = config.sight_multiplier
	_apply_team_changes()
	# survivors with a whole tank keep it; everyone else starts again with a standard one
	for p: Player in players.values():
		if not (p.rig.driver.alive and p.tank.alive):
			_strip(p)
			p.tank.fit()
		p.bought.clear()
		p.fought = false
		p.tank.present = false
	for p: Player in players.values():
		if p.active:
			_spawn(p)
	_fill_places()
	if _team_size(0) == 0 or _team_size(1) == 0:
		_to_warmup()
		return
	for p: Player in players.values():
		_send_own(p)
	_send_round_all()
	print("Round %d: %d against %d" % [number, _team_size(0), _team_size(1)])

func _to_warmup() -> void:
	phase = Defs.WARMUP
	left = 0.0
	number = 0
	wins = [0, 0]
	for p: Player in players.values():
		_hold(p)
	_send_round_all()

func _check_round() -> void:
	if phase != Defs.ROUND and phase != Defs.BUY:
		return
	if _team_size(0) == 0 or _team_size(1) == 0:
		_say_all("Waiting for players on both teams.")
		_to_warmup()
		_fill_places()
		return
	if phase == Defs.BUY:
		return
	var a := _living(0)
	var b := _living(1)
	if a == 0 and b == 0:
		_end_round(-1, "Nobody is left")
	elif a == 0 or b == 0:
		_end_round(1 if a == 0 else 0, "%s is wiped out" % Defs.TEAMS[0 if a == 0 else 1])

func _end_round(winner: int, why: String) -> void:
	phase = Defs.ROUND_END
	left = config.end_seconds
	results.append(winner)
	if winner >= 0:
		wins[winner] += 1
	for p: Player in players.values():
		if p.active:
			_pay(p, PAY.win if p.team == winner else PAY.lose, "round won" if p.team == winner else ("round drawn" if winner < 0 else "round lost"))
	_send_round_all(why)
	print("Round %d: %s (%s). Red %d, Blue %d" % [number, "draw" if winner < 0 else Defs.TEAMS[winner] + " wins", why, wins[0], wins[1]])

func _change_map(slug: String) -> void:
	print("Changing map to %s" % slug)
	terrain = Terrain.load_map(slug)
	shells.clear()
	grenades.clear()
	clouds.clear()
	for p: Player in players.values():
		_strip(p)
		p.tank.fit()
		p.rig.driver.alive = false
		p.tank.alive = false
		p.tank.present = false
	for p: Player in _reachable():
		net.welcome.rpc_id(p.peer, _welcome(p))
	_begin_match()

func _send_round_all(why := "") -> void:
	for p: Player in _reachable():
		_send_round(p, why)

func _send_round(p: Player, why := "") -> void:
	net.event.rpc_id(p.peer, "round", {"phase": phase, "left": left, "number": number, "wins": wins, "results": results, "swapped": swapped, "max": config.max_rounds, "need": config.wins_needed, "why": why, "winner": results.back() if phase == Defs.ROUND_END and results else -1})

# --- the simulation step ----------------------------------------------------------

func _physics_process(_dt: float) -> void:
	if terrain == null or peer == null:
		return
	var t0 := Time.get_ticks_usec()
	tick += 1
	_step_match()
	for p: Player in players.values():
		if p.active:
			_step_player(p)
	_step_people()
	_step_shells()
	_step_grenades()
	for c: Array in clouds.duplicate():
		c[1] -= Defs.TICK
		if c[1] <= 0.0:
			clouds.erase(c)
	_step_vision()
	if tick % 2 == 0:
		_send_snapshots()
	_send_intel()
	if tick % 30 == 0:
		for p: Player in players.values():
			p.messages = 0
			if tick % 90 == 0:
				p.requests = 0
	if (roster_dirty and tick % 10 == 1) or tick % 150 == 1:      # never together with a snapshot
		_send_roster()
	_answer_searches()
	if hosted:
		empty_for = 0.0 if players.values().any(func(p: Player) -> bool: return not p.practice) else empty_for + Defs.TICK
		if empty_for > 20.0:
			print("Nobody is here, stopping.")
			get_tree().quit()
	var took := Time.get_ticks_usec() - t0
	busy_us += took
	busy_max = maxi(busy_max, took)
	if tick % 300 == 0 and players.size() > 0:
		load_text = "load: %d players, %.1f ms average and %.1f ms worst per step (limit 33), %.0f kbit/s per player" % [players.size(), busy_us / 300000.0, busy_max / 1000.0, sent_bytes * 8.0 / 10000.0 / players.size()]
		print(load_text)
		if busy_us / 300000.0 > 30.0:
			printerr("WARNING: this server is too slow for the number of players.")
			for p: Player in players.values():
				if p.admin:
					_tell(p, "The server is falling behind. " + load_text)
		busy_us = 0
		busy_max = 0
		sent_bytes = 0

func _step_player(p: Player) -> void:
	var s := p.tank
	p.revealed = maxf(0.0, p.revealed - Defs.TICK)
	p.mg_shown = maxi(0, p.mg_shown - 1)
	p.pistol_wait = maxi(0, p.pistol_wait - 1)
	p.throw_wait = maxi(0, p.throw_wait - 1)
	p.loud = maxi(0, p.loud - 1)
	p.heat = maxf(0.0, p.heat - Defs.PISTOL_CALM * Defs.TICK)
	if s.alive and s.fire_time >= 0.0:
		s.fire_time -= Defs.TICK
		if s.fire_time < 0.0:
			_lose_tank(p, "burned out")
	if not p.rig.driver.alive:
		if not p.queue.is_empty():
			p.acked = p.queue.back().seq
			p.queue.clear()
		s.idle(Defs.TICK, terrain, tanks)
		if phase == Defs.WARMUP:
			p.respawn_in -= Defs.TICK
			if p.respawn_in <= 0.0:
				_strip(p)
				p.tank.setup(p.kind)
				_spawn(p)
				_send_own(p)
		return
	# One input is one step of time. The budget stops a client from gaining speed by sending more.
	p.budget = mini(p.budget + 1, 8)
	if p.queue.is_empty():
		p.idle += 1
		if p.idle > 10:
			p.budget = 0
			var aim: Vector3 = p.last.aim
			p.last = Wire.blank_input()
			p.last.aim = aim
			p.last.shell = s.shell_type
			p.rig.step(p.last, Defs.TICK, terrain, tanks)
			p.work = []
		return
	p.idle = 0
	var steps := 0
	while p.budget > 0 and not p.queue.is_empty() and (steps == 0 or p.queue.size() > 2) and p.rig.driver.alive:
		p.last = p.queue.pop_front()
		p.acked = p.last.seq
		p.budget -= 1
		steps += 1
		_act(p)

func _act(p: Player) -> void:
	var i := p.last
	var did := p.rig.step(i, Defs.TICK, terrain, tanks)
	if did & Rig.FIRED:
		_fire(p)
	if did & Rig.MG:
		_fire_mg(p)
	if p.rig.inside:
		p.work = []
		if p.rig.driver.health < 100.0 and p.tank.items.has("first_aid"):
			p.rig.driver.health = minf(100.0, p.rig.driver.health + 5.0 * Defs.TICK)
		if i.douse and p.douse > 0 and p.tank.fire_time >= 0.0:
			p.douse -= 1
			p.tank.fire_time = -1.0
			_send_own(p)
			_tell(p, "The fire is out.")
		if i.smoke and p.smoke > 0 and not p.rig.safe and not p.throw_held:
			p.smoke -= 1
			_launch_smoke(p)
			_send_own(p)
	else:
		if i.fire and not p.fire_held and p.pistol_wait == 0 and not p.rig.safe:
			p.pistol_wait = PISTOL_TICKS
			_fire_pistol(p)
		if i.smoke and not p.throw_held and p.throw_wait == 0 and not p.rig.safe:
			p.throw_wait = GRENADE_TICKS
			_throw_grenade(p)
		_repair(p, i.repair and not i.fire and not i.smoke)
	p.fire_held = i.fire
	p.throw_held = i.smoke
	if tick % 3 == p.id % 3 and absf(p.tank.speed()) > 1.0:
		for c in p.tank.corners(p.tank.pos, p.tank.yaw):
			terrain.crush(c.x, c.y)

func _launch_smoke(p: Player) -> void:
	var front := p.tank.basis * (Basis(Vector3.UP, p.tank.turret) * Vector3.FORWARD)
	for k in 3:
		var at := p.tank.pos + front.rotated(Vector3.UP, (k - 1) * 0.7) * 16.0
		at.y = terrain.height(at.x, at.z)
		clouds.append([at, Defs.SMOKE_S])
		for q: Player in _reachable():
			net.event.rpc_id(q.peer, "smoke", {"pos": at})

func _repair(p: Player, wanted: bool) -> void:
	var target: TankSim = null
	var part := -1
	var man := p.rig.driver
	if wanted and not man.moving:
		if p.work and by_id.has(p.work[0]):       # carry on with the same part
			var same: TankSim = by_id[p.work[0]].tank
			if _reaches(man.pos, same, p.work[1]):
				target = same
				part = p.work[1]
		if target == null:
			var best := INF
			for t: TankSim in tanks:
				if t.team != p.team or t.pos.distance_squared_to(man.pos) > 81.0:
					continue
				for k in Defs.PARTS:
					if _reaches(man.pos, t, k):
						var d := _flat(man.pos, t.part_place(k)) - (0.6 if t.part(k) == Defs.BROKEN else 0.0)
						if d < best:
							best = d
							target = t
							part = k
	if target == null:
		p.work = []
		return
	var seconds: float = Defs.REPAIR_S[part] * config.repair_multiplier / (1.4 if p.tank.items.has("toolkit") else 1.0)
	if part <= Defs.TRACK_R and target.items.has("track_links"):
		seconds /= 1.4
	target.fix[part] += Defs.TICK / seconds
	p.work = [target.id, part, minf(target.fix[part], 1.0)]
	if target.fix[part] >= 1.0:
		target.fix[part] = 0.0
		target.hp[part] = 100.0
		p.work = []
		p.repairs += 1
		if target.id != p.id:
			_pay(p, PAY.repair, "teammate's part repaired")
			_tell(by_id[target.id], "%s repaired your %s." % [p.name, Defs.PART_NAMES[part].to_lower()])
		_to(p, "fixed", {"part": part})
		roster_dirty = true

static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func _reaches(at: Vector3, t: TankSim, part: int) -> bool:
	if not t.alive or t.part(part) == Defs.OK or absf(t.speed()) > 0.3 or (part == Defs.FUEL and t.fire_time >= 0.0):
		return false
	return t.covers(at, 1.3) and _flat(at, t.part_place(part)) < t.half().x + 2.0

## Drivers on foot against moving tanks.
func _step_people() -> void:
	for p: Player in players.values():
		if not p.living() or p.rig.inside:
			p.trail.clear()
			continue
		p.trail.append([tick, p.rig.driver.pos, p.rig.driver.yaw, p.rig.driver.stance])
		if p.trail.size() > TRAIL:
			p.trail.pop_front()
		for t: TankSim in tanks:
			if t.present and t.pos.distance_squared_to(p.rig.driver.pos) < 36.0 and absf(t.speed()) > 1.0 and t.covers(p.rig.driver.pos, -0.1):
				if t.team != p.team or config.friendly_fire:
					p.last_hit_by = t.id
					_hurt_driver(p, 1000.0, "run over", t.id)
				break

func _hurt_driver(p: Player, damage: float, why: String, by: int) -> void:
	if not p.living() or p.rig.inside or phase == Defs.BUY:
		return
	var foe: Player = by_id.get(by)
	if foe and foe != p and foe.team == p.team and not config.friendly_fire and not why.begins_with("pistol"):      # a pistol hits whoever it is aimed at
		return
	p.rig.driver.health -= damage
	if foe and foe != p:
		_to(p, "hurt", {"dir": (foe.rig.at() - p.rig.driver.pos).normalized()})
	p.last_hit_by = by if by else blast_by
	if p.rig.driver.health <= 0.0:
		if foe and foe != p:
			foe.drivers += 1 if foe.team != p.team else 0
			_pay(foe, PAY.driver if foe.team != p.team else PAY.friend, "driver killed" if foe.team != p.team else "teammate killed")
		_kill_driver(p, why)

func _kill_driver(p: Player, why: String) -> void:
	if not p.rig.driver.alive:
		return
	p.rig.driver.alive = false
	p.rig.driver.health = 0.0
	p.losses += 1
	p.respawn_in = RESPAWN_S
	p.work = []
	if why:
		var foe: Player = by_id.get(p.last_hit_by)
		_to(p, "death", _blame(foe, "", p.rig.driver.pos).merged({"why": why, "tank": false, "out": true, "pos": p.rig.driver.pos}))
		for q: Player in _reachable():
			net.event.rpc_id(q.peer, "killed", {"id": p.id, "by": p.last_hit_by if by_id.has(p.last_hit_by) else 0, "why": why, "pos": p.rig.driver.pos if _sees_man(q, p) else Vector3.INF})
	_next_watch(p, 1)
	roster_dirty = true
	_check_round()

var blast_by := 0                  # who destroyed the tank that is exploding now

## What a player is told about the one who got them.
func _blame(foe: Player, with: String, at: Vector3) -> Dictionary:
	if foe == null:
		return {"by": 0, "with": with, "far": 0.0, "kind": 0, "foot": false}
	return {"by": foe.id, "with": with, "far": foe.rig.at().distance_to(at), "kind": foe.tank.kind, "foot": not foe.rig.inside}

func _next_watch(p: Player, way: int) -> void:
	if p.living():
		return
	var ids: Array = []
	for q: Player in players.values():
		if q.living() and (q.team == p.team or p.spectator):
			ids.append(q.id)
	ids.sort()
	p.watch = p.id if ids.is_empty() else ids[posmod(ids.find(p.watch) + way, ids.size())]

# --- guns -------------------------------------------------------------------------

func _fire(p: Player) -> void:
	var s := p.tank
	var sh := Ballistics.Shell.new()
	sh.id = next_shell
	next_shell += 1
	sh.owner = s.id
	sh.type = s.fired_type
	var more := 1.25 if sh.type == Defs.TUNGSTEN else 1.0
	sh.pen = [s.spec.pen[0] * more, s.spec.pen[1] * more]
	sh.pos = s.muzzle()
	var spread := 0.0012 * (2.0 if s.part(Defs.GUN) == Defs.DAMAGED else 1.0)
	var dir := (s.gun_dir() + Vector3(rng.randfn(0, spread), rng.randfn(0, spread), rng.randfn(0, spread))).normalized()
	sh.vel = dir * float(s.spec.muzzle_ms)
	shells.append(sh)
	p.revealed = REVEAL_S * (0.5 if s.items.has("flash_hider") else 1.0)
	for q: Player in players.values():
		if q.living() and q.team != p.team:
			_look(q, p)
	for q: Player in _reachable():
		if q == p or _can_see(q, p.id):
			net.event.rpc_id(q.peer, "shot", {"id": sh.id, "by": s.id, "pos": sh.pos, "vel": sh.vel})
		elif not q.spectator:
			net.event.rpc_id(q.peer, "boom", {"pos": _rough(s.pos, 80.0)})

static func _rough(at: Vector3, step: float) -> Vector3:
	return Vector3(snappedf(at.x, step), at.y, snappedf(at.z, step))

## Machine-gun rounds are instant and only matter to people on foot.
func _fire_mg(p: Player) -> void:
	p.mg_shown = 8
	var s := p.tank
	var from := s.muzzle() - s.gun_dir() * float(s.spec.barrel[0])
	var dir := (s.gun_dir() + Vector3(rng.randfn(0, 0.004), rng.randfn(0, 0.004), rng.randfn(0, 0.004))).normalized()
	var hit := _man_on_line(p, from, dir, Defs.MG_RANGE)
	if hit == null or _covered(from, dir, (hit.rig.driver.middle() - from).dot(dir), s):
		return
	_hurt_driver(hit, 27.0, "machine gun", p.id)
	_to(p, "mg_hit", {})

## The nearest person on foot that a bullet would meet, or null.
func _man_on_line(p: Player, from: Vector3, dir: Vector3, far: float) -> Player:
	var hit: Player = null
	for q: Player in players.values():
		if q == p or not q.living() or q.rig.inside:
			continue
		var m := q.rig.driver.middle() - from
		var along := m.dot(dir)
		if along <= 0.0 or along > far:
			continue
		var miss := m - dir * along
		if Vector2(miss.x, miss.z).length() < 0.45 and absf(miss.y) < DriverSim.TALL[q.rig.driver.stance] * 0.55 + 0.1:
			far = along
			hit = q
	return hit

## Does q see this person on foot?
func _sees_man(q: Player, p: Player) -> bool:
	var v := _eyes(q)
	return q == p or (v != null and (v.team == p.team or team_men[v.team].has(p.id)))

## The crew's pistol never runs out. It hurts people, and only scratches the paint of a tank.
func _fire_pistol(p: Player) -> void:
	var man := p.rig.driver
	var from := man.eye()
	var spread := man.spread(p.heat) * 0.5
	p.heat = minf(Defs.PISTOL_WILD, p.heat + Defs.PISTOL_KICK)
	var dir := (p.last.aim - from as Vector3).normalized()
	if dir == Vector3.ZERO:
		return
	dir = (dir + Vector3(rng.randfn(0, spread), rng.randfn(0, spread), rng.randfn(0, spread))).normalized()
	var far := Defs.PISTOL_RANGE
	var on := 0                    # what it hits: 0 nothing, 1 ground or a wall, 2 a tank, 3 a person
	var ground := terrain.raycast(from, from + dir * far)
	if ground != Vector3.INF:
		far = from.distance_to(ground)
		on = 1
	for t: TankSim in tanks:
		if t.present:
			var d := Ballistics.reach(t, from, dir, far)
			if d < far:
				far = d
				on = 2
	var hit: Player = null
	var zone := 0
	for q: Player in players.values():
		if q == p or not q.living() or q.rig.inside:
			continue
		var was := _was(q, p.last.view)
		var met := DriverSim.meets(from, dir, far, was[1], was[2], was[3])
		if met:
			far = met[0]
			zone = met[1]
			hit = q
			on = 3
	p.loud = 60
	for q: Player in players.values():
		if q.living() and q.team != p.team:
			_look_man(q, p)
	for q: Player in _reachable():
		if _sees_man(q, p):
			net.event.rpc_id(q.peer, "pistol", {"by": p.id, "pos": from, "dir": dir, "far": far, "on": on})
	if hit:
		var head := zone == DriverSim.HEAD
		_to(p, "mg_hit", {"head": head})
		_hurt_driver(hit, [22.0, 34.0, 140.0][zone], "pistol, head shot" if head else "pistol", p.id)

## Where q was at the moment the shooter was looking at, so that a shot hits what the shooter saw.
func _was(q: Player, view: int) -> Array:
	var back := (tick - view) & 65535
	var now := [tick, q.rig.driver.pos, q.rig.driver.yaw, q.rig.driver.stance]
	if back > 60 or q.trail.is_empty():
		return now
	var best: Array = q.trail[0]
	for t: Array in q.trail:
		if absi(t[0] - (tick - back)) <= absi(best[0] - (tick - back)):
			best = t
	return best

func _throw_grenade(p: Player) -> void:
	var man := p.rig.driver
	var g := Grenade.new()
	g.id = next_shell
	next_shell += 1
	g.owner = p.id
	g.pos = man.eye()
	g.vel = Grenade.throw((p.last.aim - g.pos as Vector3).normalized(), man.stance, man.vel)
	grenades.append(g)
	for q: Player in _reachable():
		if _sees_man(q, p) or (q.living() and q.rig.at().distance_to(g.pos) < 45.0):
			net.event.rpc_id(q.peer, "grenade", {"id": g.id, "by": p.id if _sees_man(q, p) else 0, "pos": g.pos, "vel": g.vel})

func _step_grenades() -> void:
	for g: Grenade in grenades.duplicate():
		g.step(Defs.TICK, terrain, tanks)
		if g.fuse <= 0.0:
			grenades.erase(g)
			_explode(g)

## Fragments kill people nearby. Armor stops them, but tracks, optics, gun and machine gun suffer from close by.
func _explode(g: Grenade) -> void:
	var sh := Ballistics.Shell.new()
	sh.id = g.id
	sh.owner = g.owner
	sh.type = Defs.HE
	var thrower: Player = by_id.get(g.owner)
	var hurt := {}                 # tank id -> its damaged parts
	var mine := {}
	for t: TankSim in tanks:
		if not t.alive or t.pos.distance_to(g.pos) > 9.0:
			continue
		var parts := Ballistics.blast_world(t, g.pos, rng)
		for part: int in parts:
			parts[part] *= 0.5
		if parts.is_empty() or (thrower and thrower.team == t.team and thrower.tank != t and not config.friendly_fire):
			continue
		_hurt(sh, t, parts, "grenade")
		hurt[t.id] = parts
		mine.merge(parts)
	_blast_people(g.pos + Vector3.UP * 0.2, 9.0, 180.0, g.owner, "grenade", null)
	var near := _teams_near(g.pos)
	for q: Player in _reachable():
		var v := _eyes(q)
		if q.id != g.owner and not hurt.has(q.id) and (v == null or not near[v.team]):
			continue
		var d := {"id": g.id, "result": Defs.HIT_GROUND, "pos": g.pos, "normal": Vector3.UP, "done": true, "he": true, "grenade": true, "target": 0}
		if hurt.has(q.id) or (q.id == g.owner and mine):
			d.result = Defs.HIT_OUTSIDE
			d.mine = not hurt.has(q.id)
			d.parts = hurt.get(q.id, mine).keys()
		net.event.rpc_id(q.peer, "impact", d)

## Is there a tank, wreck, wall or hill in the way?
func _covered(from: Vector3, dir: Vector3, far: float, but: TankSim) -> bool:
	for t: TankSim in tanks:
		if t != but and t.present and Ballistics.reach(t, from, dir, far) < far:
			return true
	return terrain.raycast(from, from + dir * (far - 0.3)) != Vector3.INF

func _blast_people(at: Vector3, radius: float, damage: float, by: int, why: String, but: TankSim) -> void:
	for q: Player in players.values():
		if not q.living() or q.rig.inside:
			continue
		var to := q.rig.driver.middle() - at
		var d := to.length()
		if d < radius and (d < 1.0 or not _covered(at + Vector3.UP * 0.3, to / d, d, but)):
			_hurt_driver(q, damage * (1.0 - d / radius), why, by)

func _step_shells() -> void:
	for sh: Ballistics.Shell in shells.duplicate():
		sh.life -= Defs.TICK
		if sh.life <= 0.0:
			shells.erase(sh)
			continue
		var step := sh.vel * Defs.TICK + Vector3.DOWN * 0.5 * Defs.GRAVITY * Defs.TICK * Defs.TICK
		var limit := step.length()
		var ground := terrain.raycast(sh.pos, sh.pos + step)
		if ground != Vector3.INF:
			limit = minf(limit, sh.pos.distance_to(ground))
		var best := {}
		var target: TankSim
		var factor := sh.factor
		var kept := factor
		for t: TankSim in tanks:
			if not t.present or (t.id == sh.owner and sh.bounces == 0):
				continue
			sh.factor = factor
			var r := Ballistics.hit_tank(sh, step, t, rng)
			if not r.is_empty() and r.t <= limit and (best.is_empty() or r.t < best.t):
				best = r
				target = t
				kept = sh.factor
		sh.factor = kept
		_shell_through_people(sh, step.normalized(), best.t if target else limit)
		if target != null:
			_tell_impact(sh, target, best)
			_hurt(sh, target, best.parts)
			if sh.type == Defs.HE:
				_blast_people(best.pos + best.normal * 0.3, 7.0, 130.0, sh.owner, "high-explosive", null)
			if best.done:
				shells.erase(sh)
			else:
				sh.bounces += 1
				sh.factor *= 0.5
				sh.vel = best.vel
				sh.pos = best.pos + best.normal * 0.05
		elif ground != Vector3.INF:
			shells.erase(sh)
			_tell_impact(sh, null, {"result": Defs.HIT_GROUND, "pos": ground, "normal": terrain.normal(ground.x, ground.z), "done": true, "parts": {}})
			if sh.type == Defs.HE:
				for t: TankSim in tanks:
					if t.alive and t.pos.distance_to(ground) < 9.0:
						_hurt(sh, t, Ballistics.blast_world(t, ground, rng))
				_blast_people(ground, 7.0, 130.0, sh.owner, "high-explosive", null)
			else:
				_blast_people(ground, 1.5, 90.0, sh.owner, "shell", null)
		else:
			sh.travelled += step.length()
			sh.pos += step
			sh.vel += Vector3.DOWN * Defs.GRAVITY * Defs.TICK
			if sh.pos.x < 0 or sh.pos.z < 0 or sh.pos.x > terrain.size or sh.pos.z > terrain.size:
				shells.erase(sh)

func _shell_through_people(sh: Ballistics.Shell, dir: Vector3, far: float) -> void:
	for q: Player in players.values():
		if not q.living() or q.rig.inside or q.id == sh.owner:
			continue
		var m := q.rig.driver.middle() - sh.pos
		var along := m.dot(dir)
		if along >= 0.0 and along <= far and (m - dir * along).length() < 0.6:
			_hurt_driver(q, 1000.0, "shell", sh.owner)

func _hurt(sh: Ballistics.Shell, t: TankSim, parts: Dictionary, with := "") -> void:
	var victim: Player = by_id.get(t.id)
	var shooter: Player = by_id.get(sh.owner)
	if victim == null or parts.is_empty() or not t.alive or phase == Defs.BUY:
		return
	var friend: bool = shooter != null and shooter.team == t.team and shooter != victim
	if friend and not config.friendly_fire:
		return
	victim.tank_hit = _blame(shooter, with if with else Defs.SHELL_NAMES[sh.type].to_lower() + " shell", t.pos)
	for part: int in parts:
		var before := t.part(part)
		t.hp[part] = maxf(0.0, t.hp[part] - parts[part])
		if t.part(part) == Defs.BROKEN and before != Defs.BROKEN:
			if shooter and shooter.team != t.team:
				shooter.parts += 1
				_pay(shooter, PAY.part, "")
				roster_dirty = true
			if part == Defs.FUEL and t.fire_time < 0.0:
				t.fire_time = Defs.FIRE_S
	if t.part(Defs.AMMO) == Defs.BROKEN:
		_lose_tank(victim, "ammunition exploded")

## For each team: is this place in someone's sight range?
func _teams_near(at: Vector3) -> Array[bool]:
	var near: Array[bool] = [false, false]
	for p: Player in players.values():
		if not near[p.team] and p.living() and p.rig.at().distance_to(at) < p.rig.sight():
			near[p.team] = true
	return near

func _tell_impact(sh: Ballistics.Shell, t: TankSim, r: Dictionary) -> void:
	var near := _teams_near(r.pos)
	for q: Player in _reachable():
		var mine := q.id == sh.owner
		var me := t != null and q.tank == t
		var view := _eyes(q)
		if not (mine or me or (view and near[view.team])):
			continue
		var d := {"id": sh.id, "result": r.result, "pos": r.pos, "normal": r.normal, "done": r.done, "he": sh.type == Defs.HE, "target": t.id if t and (me or mine or _can_see(q, t.id)) else 0}
		if not r.done:
			d.vel = r.vel
		if mine or me:
			d.mine = mine
			d.parts = r.parts.keys().filter(func(p: int) -> bool: return me or Defs.OUTSIDE[p])
		net.event.rpc_id(q.peer, "impact", d)

func _lose_tank(p: Player, why: String) -> void:
	if not p.tank.alive:
		return
	p.tank.alive = false
	p.tank.vl = 0.0
	p.tank.vr = 0.0
	p.tank.fire_time = -1.0
	var by: Player = by_id.get(p.tank_hit.get("by", 0))
	if by and by != p:
		if by.team != p.team:
			by.kills += 1
			_pay(by, PAY.tank, "tank destroyed")
		else:
			_pay(by, PAY.friend, "teammate destroyed")
	for q: Player in _reachable():
		net.event.rpc_id(q.peer, "lost", {"id": p.id, "by": by.id if by else 0, "why": why, "seen": q == p or _can_see(q, p.id)})
	var info: Dictionary = p.tank_hit if by else _blame(null, "", p.tank.pos)
	_to(p, "death", info.merged({"why": why, "tank": true, "out": p.rig.inside, "pos": p.tank.pos}))
	if p.rig.inside:
		_kill_driver(p, "")
	blast_by = by.id if by else 0
	_blast_people(p.tank.pos + Vector3.UP, 9.0, 160.0, 0, "exploding tank", p.tank)
	blast_by = 0
	roster_dirty = true

# --- what each player can see -----------------------------------------------------

## The player whose eyes q sees through: their own while alive, a teammate's afterwards.
func _eyes(q: Player) -> Player:
	return q if q.living() else by_id.get(q.watch)

func _can_see(q: Player, id: int) -> bool:
	var v := _eyes(q)
	if v == null:
		return false
	var other: Player = by_id.get(id)
	return other != null and (other.team == v.team or team_sees[v.team].has(id))

func _hidden(a: Vector3, b: Vector3, but_a: TankSim, but_b: TankSim) -> bool:
	var ab := b - a
	var far := ab.length()
	for c: Array in clouds:
		var k: float = clampf((c[0] + Vector3.UP * 2.0 - a).dot(ab) / (far * far), 0.0, 1.0)
		if (a + ab * k).distance_to(c[0] + Vector3.UP * 2.0) < Defs.SMOKE_R:
			return true
	for t: TankSim in tanks:
		if t.present and not t.alive and t != but_a and t != but_b:      # a wreck and the smoke just above it
			var mid := t.pos + Vector3.UP * 1.8
			var near := a + ab * clampf((mid - a).dot(ab) / (far * far), 0.0, 1.0)
			if near.distance_squared_to(mid) < 5.0 and near.distance_squared_to(a) > 9.0:
				return true
	return not terrain.line_of_sight(a, b)

func _tank_reach(q: Player, target: Player) -> float:
	var t := target.tank
	var r := q.rig.sight()
	if t.alive:
		r *= 1.5 if target.revealed > 0.0 else 1.0
		if t.still >= 3.0 and t.items.has("camo"):
			r *= 0.75
		if target.revealed <= 0.0 and terrain.bush_at(t.pos.x, t.pos.z):
			r *= 0.5
	return r

func _look(q: Player, target: Player) -> void:
	if q.rig.at().distance_to(target.tank.pos) < _tank_reach(q, target) and not _hidden(q.rig.eye(), target.tank.eye(), q.tank, target.tank):
		q.sees[target.id] = true
		team_sees[q.team][target.id] = true
	elif target.tank.alive:                 # a wreck once seen stays on the map
		q.sees.erase(target.id)

func _look_man(q: Player, target: Player) -> void:
	var man := target.rig.driver
	var r := (60.0 if man.stance == DriverSim.PRONE and target.loud == 0 else 150.0) * Defs.sight_scale
	if terrain.bush_at(man.pos.x, man.pos.z):
		r *= 0.5
	if target.living() and not target.rig.inside and q.rig.at().distance_to(man.pos) < minf(r, q.rig.sight()) and not _hidden(q.rig.eye(), man.eye(), q.tank, null):
		q.men[target.id] = true
		team_men[q.team][target.id] = true
	else:
		q.men.erase(target.id)

func _step_vision() -> void:
	# every pair is checked three times a second, spread over the steps in between
	var red: Array = []
	var blue: Array = []
	for p: Player in players.values():
		if p.active and p.tank.present:
			(red if p.team == 0 else blue).append(p)
	for r: Player in red:
		for b: Player in blue:
			# people on foot close to each other come around corners quickly: look every other step
			var close := not r.rig.inside and not b.rig.inside and (r.id + b.id + tick) % 2 == 0 and r.living() and b.living() and r.rig.driver.pos.distance_squared_to(b.rig.driver.pos) < 6400.0
			if (r.id + b.id * 7 + tick) % VISION_TICKS != 0:
				if close:
					_look_man(r, b)
					_look_man(b, r)
				continue
			for pair: Array in [[r, b], [b, r]]:
				var q: Player = pair[0]
				var o: Player = pair[1]
				if q.living():
					if o.tank.alive or not q.sees.has(o.id):
						_look(q, o)
					_look_man(q, o)
				else:
					q.sees.clear()
					q.men.clear()
	for t in 2:
		team_sees[t].clear()
		team_men[t].clear()
	for p: Player in red + blue:
		if p.living():
			team_sees[p.team].merge(p.sees)
			team_men[p.team].merge(p.men)

func _send_snapshots() -> void:
	var packed := {}
	var men := {}
	for p: Player in players.values():
		if p.active and p.tank.present:
			var one := PackedByteArray()
			Wire.pack_other(one, p.rig, p.mg_shown > 0, terrain.size, p.tank.gear() | (Defs.GEAR_SMOKE if p.smoke > 0 else 0))
			packed[p.id] = one
		if p.living() and not p.rig.inside:
			var one := PackedByteArray()
			Wire.pack_man(one, p.rig, not p.work.is_empty(), terrain.size, terrain.height(p.rig.driver.pos.x, p.rig.driver.pos.z))
			men[p.id] = one
	for p: Player in _reachable():
		if not p.living() and tick % 30 == 0 and (not by_id.has(p.watch) or not by_id[p.watch].living()):
			_next_watch(p, 1)
		var v := _eyes(p)
		var b := PackedByteArray()
		b.resize(12)
		b.encode_u32(0, tick)
		b.encode_u32(4, p.acked)
		b.encode_u8(8, int(p.living()) | int(p.active) << 1)
		b.encode_u16(9, p.watch if not p.living() else 0)
		if p.living():
			b.append_array(Wire.pack_self(p.rig, p.work))
		var many := 0
		var body := PackedByteArray()
		var people := PackedByteArray()
		if v:
			for id: int in packed:
				if id == p.id and p.living():
					continue
				if by_id[id].team == v.team or team_sees[v.team].has(id):
					body.append_array(packed[id])
					many += 1
			for id: int in men:
				if (id != p.id or not p.living()) and (by_id[id].team == v.team or team_men[v.team].has(id)):
					people.append_array(men[id])
		b.encode_u8(11, many)
		b.append_array(body)
		b.append_array(people)
		sent_bytes += b.size() + 40
		net.snapshot.rpc_id(p.peer, b)

## Once a second: rough places of engines heard nearby.
func _send_intel() -> void:
	if phase == Defs.MATCH_END:
		return
	for p: Player in _reachable():
		if p.id % 30 != tick % 30:         # once a second each, spread out to keep every step short
			continue
		var v := _eyes(p)
		if v == null or not v.living():
			continue
		var noises := PackedVector2Array()
		for o: Player in players.values():
			if not o.active or o.team == v.team or not o.tank.alive or team_sees[v.team].has(o.id):
				continue
			if absf(o.tank.speed()) > 2.0 and v.rig.at().distance_to(o.tank.pos) < 220.0:
				var at := _rough(o.tank.pos, 50.0)
				noises.append(Vector2(at.x, at.z))
		if noises.size() > 0:
			net.event.rpc_id(p.peer, "intel", {"spots": PackedVector2Array(), "noises": noises})

func _send_roster() -> void:
	roster_dirty = false
	var line := 0
	var lists := [[], [], []]              # money is shown to the own team only
	for p: Player in _people_first():
		if not p.active and not p.spectator:
			line += 1
		var row := [p.id, p.name, 2 if p.spectator else p.team, p.tank.kind if p.tank.present else p.kind, p.active, p.living(), p.kills, p.drivers, p.parts, p.repairs, p.losses,
			int(p.link.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME)), line if not p.active and not p.spectator else 0]
		for view in 3:
			lists[view].append(row + [p.money if view == p.team and not p.spectator else -1])
	for p: Player in _reachable():
		net.event.rpc_id(p.peer, "roster", {"list": lists[2 if p.spectator else p.team]})

# --- players on the same network looking for a server ------------------------------

func _answer_searches() -> void:
	if lan == null:
		return
	for _k in 5:
		if lan.get_available_packet_count() == 0:
			return
		var ask := lan.get_packet()
		# the question must be longer than the answer, so nobody can use this to flood a third party
		if ask.size() < 400 or ask.slice(0, Defs.LAN_ASK.length()).get_string_from_ascii() != Defs.LAN_ASK:
			continue
		lan.set_dest_address(lan.get_packet_ip(), lan.get_packet_port())
		lan.put_packet(JSON.stringify({"name": str(config.name).left(60), "port": config.port, "map": terrain.slug, "players": players.size(), "places": config.active_players, "locked": config.password != "", "protocol": Defs.PROTOCOL, "version": Defs.version().get_slice(",", 0)}).to_utf8_buffer())
