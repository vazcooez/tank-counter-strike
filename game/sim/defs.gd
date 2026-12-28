class_name Defs
## Shared constants and tank data. The server and every client must agree on these.

const PROTOCOL := 1
const PORT := 27500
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

static var _tanks: Dictionary = {}

static func tank(index: int) -> Dictionary:
	if _tanks.is_empty():
		_tanks = JSON.parse_string(FileAccess.get_file_as_string("res://data/tanks.json"))
	return _tanks[TANK_IDS[clampi(index, 0, TANK_IDS.size() - 1)]]

static func part_state(hp: float) -> int:
	return BROKEN if hp <= 0.0 else (DAMAGED if hp <= 60.0 else OK)
