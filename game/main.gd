extends Node
## Starts the right thing from the command line:
##   (nothing)                              the game, with its menu
##   --server [--config server.cfg] [--map farmland] [--port N] [--setting value]   a server without graphics
##   --connect host[:port] [--name N] [--team red] [--tank drover]
##   --host farmland                         the game, hosting that map at once
##   --bots N --connect host                N test players in one process

var options := {}

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var key := args[i].trim_prefix("--")
		if i + 1 < args.size() and not args[i + 1].begins_with("--"):
			options[key] = args[i + 1]
			i += 1
		else:
			options[key] = "yes"
		i += 1
	if options.has("quit-after"):
		get_tree().create_timer(float(options["quit-after"])).timeout.connect(_finish)
	if options.has("server") or OS.has_feature("dedicated_server"):
		_serve()
	elif options.has("bots"):
		for n in int(options.bots):
			_add_bot(n)
	else:
		var game: Node = load("res://view/game.gd").new()
		game.name = "Game"
		game.options = options
		add_child(game)

func _serve() -> void:
	Engine.max_fps = 60
	var net := make_net(self)
	var s := GameServer.new()
	s.name = "Server"
	add_child(s)
	if not options.has("hosted"):
		var beside := "" if OS.has_feature("editor") else OS.get_executable_path().get_base_dir() + "/"
		s.config.open(options.get("config", beside + "server.cfg"))
	for k: String in options:
		if ServerConfig.ABOUT.has(k) or k == "round_seconds":
			var wrong: String = s.config.put(k, options[k])
			if wrong:
				printerr(wrong)
	s.config.path = "" if options.has("hosted") else s.config.path
	var map: String = options.get("map", s.config.names("maps")[0])
	if not map in Defs.MAPS:
		printerr("Unknown map '%s'. Choose one of: %s" % [map, ", ".join(Defs.MAPS)])
		get_tree().quit(1)
		return
	s.hosted = options.has("hosted")
	var err := s.start(net, map)
	if err != OK:
		printerr("Could not open port %s: %s" % [s.config.port, error_string(err)])
		get_tree().quit(1)

## A Net node with its own connection, below `parent`.
static func make_net(parent: Node) -> Net:
	var net := Net.new()
	net.name = "Net"
	parent.get_tree().set_multiplayer(MultiplayerAPI.create_default_interface(), parent.get_path())
	parent.add_child(net)
	return net

static func parse_address(text: String) -> Array:
	var parts := text.strip_edges().rsplit(":", true, 1)
	if parts.size() == 2 and parts[1].is_valid_int():
		return [parts[0], clampi(int(parts[1]), 1, 65535)]
	return [text.strip_edges(), Defs.PORT]

var _bots: Array = []
var _map: Terrain

func _add_bot(n: int) -> void:
	Engine.max_fps = 30 if options.has("practice") else 60
	var holder := Node.new()
	holder.name = "Bot%d" % n
	add_child(holder)
	var c := GameClient.new()
	c.player_name = "Bot %d" % (n + 1)
	c.want_team = (n + int(options.get("first", 0))) % 2
	c.want_kind = (n / 2) % 4
	if n >= int(options.bots) - int(options.get("watchers", 0)):
		c.want_team = 2
	if options.has("map"):
		if _map == null:
			_map = Terrain.load_map(options.map)
		c.terrain = _map
	holder.add_child(c)
	var bot := Bot.new()
	bot.client = c
	holder.add_child(bot)
	_bots.append(bot)
	if options.has("key"):
		c.key = options.key + str(n)
	c.password = options.get("password", c.password)
	c.practice = options.has("practice")
	c.ended.connect(func(why: String) -> void:
		print("%s: %s" % [c.player_name, why])
		if c.practice:
			get_tree().quit())       # the hosted game is over
	var to := parse_address(options.get("connect", "127.0.0.1"))
	c.start(make_net(holder), to[0], to[1])

func _finish() -> void:
	if not _bots.is_empty():
		var total := {}
		var seen := {}
		var worst := 0.0
		var joined := 0
		var bytes := 0
		for b: Bot in _bots:
			worst = maxf(worst, b.client.corrections)
			joined += int(b.client.ready_to_show)
			bytes = maxi(bytes, b.client.got_bytes)
			for k: int in b.results:
				total[k] = total.get(k, 0) + b.results[k]
			for k: String in b.seen:
				seen[k] = seen.get(k, 0) + b.seen[k]
		var c: GameClient = _bots[0].client
		print("RESULT joined=%d/%d shots=%d ground=%d stopped=%d ricochet=%d pierced=%d outside=%d mg=%d repaired=%d worst_correction=%.2fm round=%d wins=%s phase=%d" % [joined, _bots.size(), seen.get("my_shot", 0),
			total.get(0, 0), total.get(1, 0), total.get(2, 0), total.get(3, 0), total.get(4, 0), seen.get("my_mg", 0), seen.get("fixed", 0), worst, c.round_info.number, c.round_info.wins, c.round_info.phase])
	get_tree().quit()
