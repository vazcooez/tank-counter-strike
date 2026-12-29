class_name Keys
## Every control and the key or mouse button it is on. Mouse buttons are stored as negative numbers.

const GROUPS: Array[String] = ["Everywhere", "In the tank", "Crew on foot"]
enum { ALL, TANK, CREW }
const LIST := [       # action, what it does, standard key, group
	["forward", "Forward", KEY_W, ALL], ["back", "Back", KEY_S, ALL], ["left", "Left", KEY_A, ALL], ["right", "Right", KEY_D, ALL],
	["use", "Leave or enter the tank (hold)", KEY_E, ALL], ["shop", "Shop", KEY_B, ALL], ["scores", "Scoreboard (hold)", KEY_TAB, ALL],
	["chat", "Chat to everyone", KEY_Y, ALL], ["team_chat", "Chat to team", KEY_U, ALL], ["help", "Show or hide the keys", KEY_F1, ALL], ["tips", "How to destroy a tank with one shell", KEY_H, ALL],
	["fire", "Fire main gun", -MOUSE_BUTTON_LEFT, TANK], ["mg", "Fire machine gun", KEY_SPACE, TANK], ["sight", "View from the turret", -MOUSE_BUTTON_RIGHT, TANK],
	["shell1", "Armor-piercing shells", KEY_1, TANK], ["shell2", "High-explosive shells", KEY_2, TANK], ["shell3", "Tungsten shells", KEY_3, TANK],
	["smoke", "Launch smoke", KEY_G, TANK], ["douse", "Fire extinguisher", KEY_F, TANK],
	["turn", "Turn the camera (hold)", -MOUSE_BUTTON_MIDDLE, TANK], ["turn_left", "Turn the camera left", KEY_LEFT, TANK], ["turn_right", "Turn the camera right", KEY_RIGHT, TANK],
	["shoot", "Shoot, or throw what you hold", -MOUSE_BUTTON_LEFT, CREW], ["throw", "Throw a grenade at once", KEY_G, CREW],
	["weapon1", "Pistol", KEY_1, CREW], ["weapon2", "Grenade", KEY_2, CREW], ["jump", "Jump", KEY_SPACE, CREW], ["crouch", "Crouch (hold)", KEY_CTRL, CREW],
	["prone", "Lie down", KEY_Z, CREW], ["walk", "Walk quietly (hold)", KEY_SHIFT, CREW], ["repair", "Repair (hold)", KEY_R, CREW],
]
static var on: Dictionary = {}

static func open(settings: ConfigFile) -> void:
	for k: Array in LIST:
		on[k[0]] = settings.get_value("keys", k[0], k[2])

static func put(settings: ConfigFile, action: String, code: int) -> void:
	for k: String in on:               # one key, one job: swap if it was taken. Tank and crew keys may be the same
		if on[k] == code and (group(k) == group(action) or ALL in [group(k), group(action)]):
			on[k] = on[action]
			settings.set_value("keys", k, on[k])
	on[action] = code
	settings.set_value("keys", action, code)

static func group(action: String) -> int:
	for k: Array in LIST:
		if k[0] == action:
			return k[3]
	return ALL

static func reset(settings: ConfigFile) -> void:
	if settings.has_section("keys"):
		settings.erase_section("keys")
	open(settings)

static func down(action: String) -> bool:
	var c: int = on[action]
	return Input.is_mouse_button_pressed(-c) if c < 0 else Input.is_physical_key_pressed(c)

static func code(e: InputEvent) -> int:
	if e is InputEventMouseButton:
		return -e.button_index
	return e.physical_keycode if e is InputEventKey and not e.echo else 0

static func title(action: String) -> String:
	var c: int = on[action]
	if c < 0:
		return ["", "Left click", "Right click", "Middle button", "Wheel up", "Wheel down"][-c] if -c < 6 else "Mouse %d" % -c
	var shown := DisplayServer.keyboard_get_label_from_physical(c) if DisplayServer.get_name() != "headless" else c
	return OS.get_keycode_string(shown if shown else c)
