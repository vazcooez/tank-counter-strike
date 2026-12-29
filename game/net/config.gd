class_name ServerConfig
## Server settings, kept in a plain text file that the owner can edit between matches.

const ABOUT := {
	"name": ["Tank server", "Shown to players"],
	"port": [27500, "UDP port; open or forward it for players outside your network"],
	"password": ["", "Players must type this to join; empty = open to all"],
	"admin_password": ["", "For /login in the chat; empty = no admin commands"],
	"active_players": [40, "Players who fight at the same time, both teams together (2 to 40)"],
	"starting_money": [4000, "Money at the start of a match (0 to 16000)"],
	"earn_money": [true, "Players earn money during the match"],
	"buy_seconds": [30, "Length of the buy phase"],
	"round_minutes": [10000, "Playing time: the longest a round can last, in minutes (1 to 100000)"],
	"end_seconds": [8, "Pause after a round"],
	"wins_needed": [7, "Round wins that end the match"],
	"max_rounds": [13, "The match also ends after this many rounds"],
	"maps": ["all", "all, or a list such as: farmland, quarry, ruined_town"],
	"team_balance": [true, "Refuse joining a team that is already 2 or more larger"],
	"friendly_fire": [false, "Shells, machine guns and grenades also hurt teammates. Pistols always do"],
	"tanks": ["all", "all, or a list of: kestrel, drover, bulwark, thornback"],
	"sight_multiplier": [1.0, "Sight range of every tank and driver (0.3 to 3)"],
	"repair_multiplier": [1.0, "Repair time (0.1 to 5)"],
}
const LIMITS := {"port": [1, 65535], "active_players": [2, 40], "starting_money": [0, 16000], "buy_seconds": [1, 300], "round_minutes": [1, 100000], "end_seconds": [1, 60],
	"wins_needed": [1, 99], "max_rounds": [1, 199], "sight_multiplier": [0.3, 3.0], "repair_multiplier": [0.1, 5.0]}

var values: Dictionary = {}
var path := ""

func _init() -> void:
	for k: String in ABOUT:
		values[k] = ABOUT[k][0]

func _get(key: StringName) -> Variant:
	return values.get(String(key)) if values and values.has(String(key)) else null

## Returns "" or what is wrong with the value.
func put(key: String, text: String) -> String:
	if key == "round_seconds":                  # the name in older versions, and handy for tests
		if not text.strip_edges().is_valid_float():
			return "'round_seconds' must be a number."
		values.round_minutes = clampf(text.to_float(), 10.0, 6000000.0) / 60.0
		return ""
	if not ABOUT.has(key):
		return "Unknown setting '%s'." % key
	var now: Variant = ABOUT[key][0]
	text = text.strip_edges()
	if now is bool:
		if not text.to_lower() in ["true", "false", "on", "off", "yes", "no", "1", "0"]:
			return "'%s' must be on or off." % key
		values[key] = text.to_lower() in ["true", "on", "yes", "1"]
	elif now is int or now is float:
		if not text.is_valid_float():
			return "'%s' must be a number." % key
		var x := clampf(text.to_float(), LIMITS[key][0], LIMITS[key][1])
		values[key] = int(x) if now is int else x
	else:
		if key in ["maps", "tanks"]:
			var known: Array = Defs.MAPS if key == "maps" else Defs.TANK_IDS
			for one in text.split(",", false):
				if one.strip_edges() != "all" and not one.strip_edges() in known:
					return "Unknown name '%s'. Known: %s" % [one.strip_edges(), ", ".join(known)]
			if text == "":
				text = "all"
		values[key] = text.left(100)
	return ""

func names(key: String) -> Array:
	var all: Array = Defs.MAPS if key == "maps" else Defs.TANK_IDS
	var list: Array = []
	for one in String(values[key]).split(",", false):
		if one.strip_edges() == "all":
			return all.duplicate()
		list.append(one.strip_edges())
	return list if not list.is_empty() else all.duplicate()

## Read the file. A missing one is written with every setting explained.
func open(file: String) -> void:
	path = file
	if not FileAccess.file_exists(file):
		var f := FileAccess.open(file, FileAccess.WRITE)
		if f == null:
			printerr("Could not write %s, using standard settings." % file)
			return
		f.store_string("# Tank Counter-Strike server settings.\n# Changes are read at the start of the next match.\n\n")
		for k: String in ABOUT:
			f.store_string("# %s\n%s = %s\n\n" % [ABOUT[k][1], k, values[k]])
		print("Settings written to %s" % ProjectSettings.globalize_path(file))
		return
	reload()

func reload() -> void:
	if path == "" or not FileAccess.file_exists(path):
		return
	for line in FileAccess.get_file_as_string(path).split("\n"):
		line = line.strip_edges()
		if line == "" or line.begins_with("#") or not "=" in line:
			continue
		if line.replace(" ", "") == "round_seconds=360":      # the old standard value, which nobody chose
			continue
		var wrong := put(line.get_slice("=", 0).strip_edges(), line.substr(line.find("=") + 1))
		if wrong:
			printerr("%s: %s" % [path.get_file(), wrong])
