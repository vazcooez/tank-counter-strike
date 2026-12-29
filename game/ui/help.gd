class_name Help
extends PanelContainer
## How to destroy a tank with one shell: where its ammunition is, seen from the side and the front,
## and which sides the player's own gun can pierce.

const SIDE_VIEW := Vector2i(270, 112)
const FRONT_VIEW := Vector2i(130, 112)
var verdicts: Array = []           # one row of labels for each tank
var views: Array[SubViewport] = []
var gun_label: Label
var sight_tip: Label
var stage: SubViewport             # holds the four tanks; the others look into its world

func _ready() -> void:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	add_child(v)
	var top := Style.row(v)
	var title := Style.label("Destroy a tank with one shell", 26)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	top.add_child(title)
	top.add_child(Style.button("Close", 110, func() -> void: visible = false))
	v.add_child(Style.label("Send an armor-piercing shell through its ammunition, marked red. The tank explodes at once.", 17, Style.GOLD))
	var both := Style.row(v, 26)
	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 6)
	both.add_child(left)
	gun_label = Style.label("", 15, Color(Style.INK, 0.8))
	left.add_child(gun_label)
	for i in Defs.TANK_IDS.size():
		_tank(left, i)
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 9)
	right.custom_minimum_size.x = 400
	both.add_child(right)
	sight_tip = _tip(right, "Aim precisely", "")
	_tip(right, "Aim low", "The ammunition lies low in the hull, under the turret. A hit in the turret does not reach it.")
	_tip(right, "Side: just ahead of the middle", "Both sides work, and the armor is much thinner there than in front.")
	_tip(right, "Front: right of the middle", "As you face the tank. Its front armor must be weaker than your gun.")
	_tip(right, "Hit it square and close", "Shells bounce off at a flat angle. Under 100 m a good aim nearly always works; at 300 m only about one in three.")
	_tip(right, "Use armor-piercing shells", "Tungsten pierces thicker armor but needs two hits. High-explosive is too weak for this.")
	_tip(right, "When it does not explode", "Wet ammunition stowage takes two hits. Two or three hits in the fuel tank, on its right side behind the middle, set it on fire.")

func _tip(parent: Node, head: String, text: String) -> Label:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 1)
	parent.add_child(box)
	box.add_child(Style.label(head, 16, Style.GOLD))
	var l := Style.label(text, 14, Color(Style.INK, 0.88))
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 400
	box.add_child(l)
	return l

func _tank(parent: Node, i: int) -> void:
	var row := Style.row(parent, 8)
	for front: bool in [false, true]:
		var pic := TextureRect.new()
		pic.custom_minimum_size = FRONT_VIEW if front else SIDE_VIEW
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		row.add_child(pic)
		pic.set_meta("tank", i)
		pic.set_meta("front", front)
		pic.add_to_group("help_pictures")
		pic.draw.connect(_mark.bind(pic))
	var words := VBoxContainer.new()
	words.alignment = BoxContainer.ALIGNMENT_CENTER
	words.custom_minimum_size.x = 190
	words.add_theme_constant_override("separation", 2)
	row.add_child(words)
	words.add_child(Style.label(Defs.tank(i).name, 17))
	var lines: Array = []
	for face in 3:
		var l := Style.label("", 14)
		words.add_child(l)
		lines.append(l)
	verdicts.append(lines)

## Can a gun reach the ammunition through this side at 100 m? 2 yes, 1 with luck, 0 no.
static func can(gun: Dictionary, target: int, face: String) -> int:
	var armor: float = Defs.tank(target).armor[face]
	var least := 0.72 if face == "side" else 0.9            # a track in the way takes some of the force
	return 2 if gun.pen[0] * least >= armor else (1 if gun.pen[0] * 1.1 >= armor else 0)

func open(own: Dictionary) -> void:
	if stage == null:
		_paint()
	gun_label.text = "Left: its side and front. Right: can your %s pierce it at 100 m?" % own.name
	sight_tip.text = "Stop, then press %s for the turret view. It shows exactly where the gun points." % Keys.title("sight").to_lower()
	for i in verdicts.size():
		for f in 3:
			var face: String = ["front", "side", "rear"][f]
			var can_it := can(own, i, face)
			verdicts[i][f].text = "%s %d mm: %s" % [face.capitalize(), Defs.tank(i).armor[face], ["no", "with luck", "yes"][can_it]]
			verdicts[i][f].add_theme_color_override("font_color", [Style.BAD, Style.WARN, Style.GOOD][can_it])
	visible = true

## Pictures of the real models, made once, when the page is opened for the first time.
func _paint() -> void:
	stage = SubViewport.new()
	stage.own_world_3d = true
	stage.size = Vector2i(2, 2)
	stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(stage)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.2, 0.215, 0.17)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.8, 0.85, 0.95)
	env.ambient_light_energy = 0.7
	var air := WorldEnvironment.new()
	air.environment = env
	stage.add_child(air)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-40), deg_to_rad(-140), 0)
	sun.light_energy = 1.1
	stage.add_child(sun)
	for i in Defs.TANK_IDS.size():
		var t := TankView.new()
		stage.add_child(t)
		t.build(i, true)
		for p: Node3D in [t.smoke, t.fire, t.dust]:
			p.visible = false
		t.position = Vector3(i * 60.0, 0, 0)
	for pic: TextureRect in get_tree().get_nodes_in_group("help_pictures"):
		if not is_ancestor_of(pic):
			continue
		var front: bool = pic.get_meta("front")
		var spec := Defs.tank(pic.get_meta("tank"))
		var look := SubViewport.new()
		look.size = (FRONT_VIEW if front else SIDE_VIEW) * 2
		look.world_3d = stage.find_world_3d()
		look.msaa_3d = Viewport.MSAA_4X
		look.render_target_update_mode = SubViewport.UPDATE_ONCE
		add_child(look)
		views.append(look)
		var camera := Camera3D.new()
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = 4.0
		camera.far = 25.0
		look.add_child(camera)
		var middle: float = (spec.turret_z - spec.turret[2] * 0.5 - spec.barrel[0] + spec.hull[2] * 0.5) * 0.5
		camera.position = Vector3(pic.get_meta("tank") * 60.0, 1.45, -12.0) if front else Vector3(pic.get_meta("tank") * 60.0 - 12.0, 1.45, middle)
		camera.rotation.y = PI if front else -PI / 2.0
		camera.current = true
		pic.texture = look.get_texture()
		var box: Dictionary = Ballistics.inner_boxes(spec).filter(func(b: Dictionary) -> bool: return b.part == Defs.AMMO)[0]
		var a: Vector2 = Vector2(-box.c.x, box.c.y) if front else Vector2(box.c.z - middle, box.c.y)
		var h: Vector2 = Vector2(box.h.x, box.h.y) if front else Vector2(box.h.z, box.h.y)
		var k := (FRONT_VIEW if front else SIDE_VIEW).y / 4.0
		var size_px := Vector2(FRONT_VIEW if front else SIDE_VIEW)
		pic.set_meta("mark", Rect2(size_px * 0.5 + Vector2(a.x - h.x, 1.45 - a.y - h.y) * k, h * 2.0 * k))
		pic.queue_redraw()

func _mark(pic: TextureRect) -> void:
	if pic.has_meta("mark"):
		var r: Rect2 = pic.get_meta("mark")
		pic.draw_rect(r, Color(1.0, 0.15, 0.08, 0.6))
		pic.draw_rect(r, Color(1.0, 0.85, 0.8), false, 1.5)
