class_name Defs
## Shared constants and tank data. The server and every client must agree on these.

const PROTOCOL := 4

## Such as "v0.2.30, network version 3". Games with the same network version can play together.
static func version() -> String:
	return "v%s, network version %d" % [ProjectSettings.get_setting("application/config/version", "?"), PROTOCOL]
const PORT := 27500
const LAN_PORT := 27499             # answers searches on the local network
const LAN_ASK := "TANKS-WHO-IS-THERE"
const TICK := 1.0 / 30.0
const GRAVITY := 9.81
const MAX_ACTIVE := 40

enum { ROAD, GRASS, MUD, SHALLOW, DEEP, SAND, SNOW, ICE, ROCK }
const GROUND_SPEED: Array[float] = [1.0, 0.8, 0.45, 0.4, 0.0, 0.65, 0.6, 0.7, 0.7]
const GROUND_GRIP: Array[float] = [0.9, 0.75, 0.5, 0.5, 0.3, 0.55, 0.45, 0.2, 0.75]

enum { TRACK_L, TRACK_R, ENGINE, GUN, RING, OPTICS, MG, FUEL, AMMO }
const PARTS := 9
const PART_NAMES: Array[String] = ["Left track", "Right track", "Engine", "Main gun", "Turret ring", "Optics", "Machine gun", "Fuel tank", "Ammunition"]
const OUTSIDE: Array[bool] = [true, true, false, true, false, true, true, false, false]
enum { OK, DAMAGED, BROKEN }

enum { AP, HE, TUNGSTEN }
const SHELL_NAMES: Array[String] = ["Armor-piercing", "High-explosive", "Tungsten"]

enum { HIT_GROUND, HIT_STOPPED, HIT_RICOCHET, HIT_PIERCED, HIT_OUTSIDE }

const MAPS: Array[String] = ["farmland", "ruined_town", "desert_dunes", "frozen_lake", "mountain_pass", "river_crossing", "deep_forest", "coastal_bluffs", "marshland", "quarry"]
const TANK_IDS: Array[String] = ["kestrel", "drover", "bulwark", "thornback"]

## Seconds of work beside the tank for each part, from broken or damaged to working.
const REPAIR_S: Array[float] = [15.0, 15.0, 25.0, 20.0, 20.0, 10.0, 10.0, 15.0, 25.0]
const FIRE_S := 15.0
const SWITCH_S := 2.0                # climbing in or out
const MG_TICKS := 3                  # one round every 3 steps, 600 a minute
const MG_RANGE := 450.0
const FOOT_SIGHT := 250.0
const PISTOL_RANGE := 100.0
const PISTOL_KICK := 0.011          # what each shot adds to the spread
const PISTOL_WILD := 0.05           # the most it adds up to
const PISTOL_CALM := 0.05           # how much of it goes away in a second
const SMOKE_S := 15.0
const SMOKE_R := 8.0
const ZONE_R := 60.0                 # tanks stay this near their spawn in the buy phase

enum { WARMUP, BUY, ROUND, ROUND_END, MATCH_END }
const TEAMS: Array[String] = ["Red", "Blue"]

## Equipment that everyone can see on a tank (and binoculars, for teammates who watch), one bit each.
const GEAR: Array[String] = ["side_skirts", "front_plates", "track_links", "sandbags", "camo", "flash_hider", "wide_tracks", "periscope", "binoculars"]
const GEAR_SMOKE := 1 << 9

static var sight_scale := 1.0        # server setting, sent to every client
static var _items: Dictionary = {}
static var _tanks: Dictionary = {}

static func items() -> Dictionary:
	if _items.is_empty():
		_items = JSON.parse_string(FileAccess.get_file_as_string("res://data/items.json"))
	return _items

static func tank(index: int) -> Dictionary:
	if _tanks.is_empty():
		_tanks = JSON.parse_string(FileAccess.get_file_as_string("res://data/tanks.json"))
	return _tanks[TANK_IDS[clampi(index, 0, TANK_IDS.size() - 1)]]

static func part_state(hp: float) -> int:
	return BROKEN if hp <= 0.0 else (DAMAGED if hp <= 60.0 else OK)
