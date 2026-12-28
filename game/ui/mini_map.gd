class_name MiniMap
extends Control
## The map in the corner. The player is in the middle and the tank's forward is up, so the map turns
## with the tank. On foot, up is where the camera looks. What is out of sight is dark, as on the ground.

const SIDE := 238.0
var hud: Hud
var ground: ColorRect
var paint: ShaderMaterial
var turn := 0.0                   # yaw that points up
var reach := 400.0                # metres from the middle to the edge
var middle := Vector2.ZERO        # map place in the middle
var fresh := true

func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	size = Vector2(SIDE, SIDE)
	clip_contents = true
	ground = ColorRect.new()
	ground.show_behind_parent = true
	ground.mouse_filter = MOUSE_FILTER_IGNORE
	ground.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	paint = ShaderMaterial.new()
	paint.shader = load("res://shaders/map.gdshader")
	paint.set_shader_parameter("map", hud.map_image)
	paint.set_shader_parameter("map_size", hud.game.client.terrain.size)
	ground.material = paint
	add_child(ground)

func _process(dt: float) -> void:
	var g: Node = hud.game
	var c: GameClient = g.client
	if c == null or not c.ready_to_show:
		return
	position = hud.size - Vector2(SIDE + 24, SIDE + 24)
	var up: float = g.cam_yaw
	var sight := 400.0
	if c.living:
		sight = c.rig.sight()
		if c.rig.inside:
			up = c.me.yaw
	elif c.remotes.has(c.watch) and not c.walkers.has(c.watch):
		up = c.remotes[c.watch].sim.yaw
	turn = up if fresh else lerp_angle(turn, up, minf(1.0, dt * 10.0))
	var want := clampf(sight * 1.15, 260.0, 620.0)
	reach = want if fresh else lerpf(reach, want, minf(1.0, dt * 4.0))
	fresh = false
	middle = Vector2(g.cam_focus.x, g.cam_focus.z)
	paint.set_shader_parameter("middle", middle)
	paint.set_shader_parameter("turn", turn)
	paint.set_shader_parameter("reach", reach)
	queue_redraw()

## A place on the battlefield -> a point in this control.
func spot(x: float, z: float) -> Vector2:
	return Vector2(SIDE, SIDE) * 0.5 + (Vector2(x, z) - middle).rotated(turn) * SIDE * 0.5 / reach

func at(p: Vector3) -> Vector2:
	return spot(p.x, p.z)

## The same, but places beyond the edge are shown at the edge.
func held(p: Vector2) -> Vector2:
	var m := Vector2(SIDE, SIDE) * 0.5
	var d := p - m
	var most := SIDE * 0.5 - 6.0
	return m + d * minf(1.0, most / maxf(maxf(absf(d.x), absf(d.y)), 0.001))

## Red is a diamond and Blue a circle, so the teams differ by shape as well as color.
func _mark(p: Vector2, team: int, r: float, col: Color) -> void:
	p = held(p)
	if team == 0:
		draw_colored_polygon(PackedVector2Array([p + Vector2(0, -r * 1.25), p + Vector2(r * 1.25, 0), p + Vector2(0, r * 1.25), p + Vector2(-r * 1.25, 0)]), col)
	else:
		draw_circle(p, r, col)

func _draw() -> void:
	var c: GameClient = hud.game.client
	if c == null or not c.ready_to_show:
		return
	var k := SIDE * 0.5 / reach
	var m := Vector2(SIDE, SIDE) * 0.5
	if c.living:
		draw_arc(at(c.rig.at()), c.rig.sight() * k, 0, TAU, 72, Color(1, 1, 1, 0.6), 1.3, true)
	if c.round_info.phase == Defs.BUY and c.me.hold.z > 0:
		draw_arc(spot(c.me.hold.x, c.me.hold.y), c.me.hold.z * k, 0, TAU, 40, Style.GOLD, 1.5, true)
	for p: Array in hud.pings:
		draw_arc(held(at(p[0])), 5 + 8 * (1 - p[1] / 2.5), 0, TAU, 20, Color(1, 0.8, 0.3, minf(1, p[1] / 2.5)), 2, true)
	var foe := Style.team(1 - c.view_team())
	for p: Array in hud.spots:
		_mark(spot(p[0].x, p[0].y), 1 - c.view_team(), 3.6, Color(foe, 0.7))
	for id: int in hud.ghosts:
		if not c.remotes.has(id):
			_mark(at(hud.ghosts[id][0]), hud.ghosts[id][1], 4.0, Color(foe, 0.15 + 0.1 * hud.ghosts[id][2]))
	for r: GameClient.Remote in c.remotes.values():
		var p := at(r.sim.pos)
		if r.sim.alive:
			_mark(p, r.sim.team, 4.0, Style.team(r.sim.team))
		else:
			draw_line(p - Vector2(3, 3), p + Vector2(3, 3), Color(0.1, 0.1, 0.1), 2)
			draw_line(p - Vector2(3, -3), p + Vector2(3, -3), Color(0.1, 0.1, 0.1), 2)
	for w: GameClient.Walker in c.walkers.values():
		draw_circle(held(at(w.man.pos)), 2.2, Style.team(c.roster.get(w.id, {}).get("team", 0)))
	if c.living:
		if not c.rig.inside and c.me.alive:
			draw_rect(Rect2(held(at(c.me.pos)) - Vector2(3.5, 3.5), Vector2(7, 7)), Style.INK, false, 1.5)
		draw_set_transform(at(c.rig.at()), turn - (c.me.yaw if c.rig.inside else c.rig.driver.yaw))
		draw_colored_polygon(PackedVector2Array([Vector2(0, -11), Vector2(8, 9), Vector2(0, 5), Vector2(-8, 9)]), Color(0, 0, 0, 0.75))
		draw_colored_polygon(PackedVector2Array([Vector2(0, -8), Vector2(5.5, 6), Vector2(0, 3), Vector2(-5.5, 6)]), Color.WHITE)
		draw_set_transform(Vector2.ZERO)
	# the letter N stays at the side of the map that is really north
	var way := Vector2(0, -1).rotated(turn)
	var n := m + way * (SIDE * 0.5 - 13.0) / maxf(absf(way.x), absf(way.y))
	draw_circle(n, 9, Color(0, 0, 0, 0.6))
	draw_string(hud.font, n + Vector2(-9, 5), "N", HORIZONTAL_ALIGNMENT_CENTER, 18, 14, Style.INK)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.05, 0.06, 0.045), false, 6.0)
