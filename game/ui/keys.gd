class_name Keys
## Every control and the key or mouse button it is on. Mouse buttons are stored as negative numbers.

const LIST := [
	["forward", "Drive or walk forward", KEY_W], ["back", "Drive or walk back", KEY_S], ["left", "Turn or walk left", KEY_A], ["right", "Turn or walk right", KEY_D],
	["fire", "Fire main gun, or pistol on foot", -MOUSE_BUTTON_LEFT], ["mg", "Fire machine gun", KEY_SPACE], ["sight", "View from the turret", -MOUSE_BUTTON_RIGHT],
	["shell1", "Armor-piercing shells", KEY_1], ["shell2", "High-explosive shells", KEY_2], ["shell3", "Tungsten shells", KEY_3],
	["use", "Leave or enter the tank (hold)", KEY_E], ["repair", "Repair on foot (hold)", KEY_R],
	["sprint", "Sprint on foot", KEY_SHIFT], ["crouch", "Crouch on foot", KEY_C], ["prone", "Lie down on foot", KEY_Z],
	["douse", "Fire extinguisher", KEY_F], ["smoke", "Launch smoke, or throw a grenade on foot", KEY_G], ["shop", "Shop", KEY_B], ["scores", "Scoreboard (hold)", KEY_TAB],
	["chat", "Chat to everyone", KEY_Y], ["team_chat", "Chat to team", KEY_U], ["turn", "Turn the camera (hold)", -MOUSE_BUTTON_MIDDLE],
	["turn_left", "Turn the camera left", KEY_LEFT], ["turn_right", "Turn the camera right", KEY_RIGHT],
]
static var on: Dictionary = {}

static func open(settings: ConfigFile) -> void:
	for k: Array in LIST:
		on[k[0]] = settings.get_value("keys", k[0], k[2])

static func put(settings: ConfigFile, action: String, code: int) -> void:
	for k: String in on:               # one key, one job: swap if it was taken
		if on[k] == code:
			on[k] = on[action]
			settings.set_value("keys", k, on[k])
	on[action] = code
	settings.set_value("keys", action, code)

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
