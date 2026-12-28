extends Node
## Starts the right thing from the command line:
##   (nothing)                              the game, with its menu
##   --server [--map farmland] [--port N]   a server without graphics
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
	var map: String = options.get("map", "farmland")
	if not map in Defs.MAPS:
		printerr("Unknown map '%s'. Choose one of: %s" % [map, ", ".join(Defs.MAPS)])
		get_tree().quit(1)
		return
	s.server_name = options.get("name", "Tank server")
	s.hosted = options.has("hosted")
	var err := s.start(net, map, int(options.get("port", Defs.PORT)))
	if err != OK:
		printerr("Could not open port %s: %s" % [options.get("port", Defs.PORT), error_string(err)])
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
	Engine.max_fps = 60
	var holder := Node.new()
	holder.name = "Bot%d" % n
	add_child(holder)
	var c := GameClient.new()
	c.player_name = "Bot %d" % (n + 1)
	c.want_team = n % 2
	c.want_kind = n % 4
	if options.has("map"):
		if _map == null:
			_map = Terrain.load_map(options.map)
		c.terrain = _map
	holder.add_child(c)
	var bot := Bot.new()
	bot.client = c
	holder.add_child(bot)
	_bots.append(bot)
	c.ended.connect(func(why: String) -> void: print("%s: %s" % [c.player_name, why]))
	var to := parse_address(options.get("connect", "127.0.0.1"))
	c.start(make_net(holder), to[0], to[1])

func _finish() -> void:
	if not _bots.is_empty():
		var shots := 0
		var worst := 0.0
		var total := {}
		var joined := 0
		for b: Bot in _bots:
			shots += b.shots
			worst = maxf(worst, b.client.corrections)
			joined += int(b.client.active)
			for k: int in b.results:
				total[k] = total.get(k, 0) + b.results[k]
		print("RESULT joined=%d/%d shots=%d ground=%d stopped=%d ricochet=%d pierced=%d outside=%d worst_correction=%.2fm" % [joined, _bots.size(), shots, total.get(0, 0), total.get(1, 0), total.get(2, 0), total.get(3, 0), total.get(4, 0), worst])
	get_tree().quit()
