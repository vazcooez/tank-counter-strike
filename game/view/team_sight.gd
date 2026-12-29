class_name TeamSight
extends Node
## Which ground the teammates see, all together: a map from above with one spot for each 10 m.
## One teammate is worked out at a time on a worker thread, so a full team costs no more than a few.

const CELL := 10.0
const PAUSE_S := 0.1              # rest between two teammates
const BLEND_S := 0.3

var terrain: Terrain
var side := 0                     # spots from side to side
var many: PackedByteArray         # how many teammates see each spot
var lit: PackedByteArray          # 255 where someone does
var cells: Dictionary = {}        # id -> the spots this teammate sees
var done: Dictionary = {}         # id -> [eye, range, time] when last worked out
var task := -1
var rest := 0.0
var clock := 0.0
var blend := 1.0
var changed := false
var pictures: Array[ImageTexture] = [null, null]

func _ready() -> void:
	side = ceili(terrain.size / CELL)
	many.resize(side * side)
	lit.resize(side * side)
	RenderingServer.global_shader_parameter_set("team_width", 0.0)

func _exit_tree() -> void:
	if task >= 0:
		WorkerThreadPool.wait_for_task_completion(task)
	RenderingServer.global_shader_parameter_set("team_width", 0.0)

## Call every frame with the eyes of all living teammates: id -> [eye, range]
func follow(eyes: Dictionary, dt: float) -> void:
	clock += dt
	rest -= dt
	blend = minf(1.0, blend + dt / BLEND_S)
	RenderingServer.global_shader_parameter_set("team_blend", blend)
	if task >= 0:
		if not WorkerThreadPool.is_task_completed(task):
			return
		WorkerThreadPool.wait_for_task_completion(task)
		task = -1
		changed = true
		rest = PAUSE_S
	if changed and blend >= 1.0:
		_show()
	if rest > 0.0:
		return
	for id: int in done.keys():            # out, or on the other side now
		if not eyes.has(id):
			done.erase(id)
			task = WorkerThreadPool.add_task(_work.bind(id, Vector3.ZERO, 0.0))
			return
	var next := 0
	var oldest := INF
	for id: int in eyes:
		var was: Array = done.get(id, [Vector3.INF, 0.0, -1.0])
		if was[2] < oldest and (was[2] < 0.0 or was[0].distance_to(eyes[id][0]) > 3.0 or absf(was[1] - eyes[id][1]) > 5.0):
			oldest = was[2]
			next = id
	if next:
		done[next] = [eyes[next][0], eyes[next][1], clock]
		task = WorkerThreadPool.add_task(_work.bind(next, eyes[next][0], eyes[next][1]))

func _show() -> void:
	changed = false
	var picture := Image.create_from_data(side, side, false, Image.FORMAT_R8, lit)
	picture.resize(side / 2, side / 2, Image.INTERPOLATE_BILINEAR)      # round off the corners of the spots
	picture.resize(side * 2, side * 2, Image.INTERPOLATE_CUBIC)
	var fresh := ImageTexture.create_from_image(picture)
	pictures = [pictures[1] if pictures[1] else fresh, fresh]
	RenderingServer.global_shader_parameter_set("team_picture_before", pictures[0])
	RenderingServer.global_shader_parameter_set("team_picture_now", pictures[1])
	RenderingServer.global_shader_parameter_set("team_width", side * CELL)
	RenderingServer.global_shader_parameter_set("team_blend", 0.0)
	blend = 0.0

## On the worker thread: replace what one teammate sees.
func _work(id: int, eye: Vector3, reach: float) -> void:
	for c: int in cells.get(id, PackedInt32Array()):
		many[c] -= 1
		if many[c] == 0:
			lit[c] = 0
	cells.erase(id)
	if reach <= 0.0:
		return
	var now := spots(terrain, eye, reach, side)
	for c: int in now:
		many[c] += 1
		lit[c] = 255
	cells[id] = now

## The spots in sight, by the same rule as SightMap.sweep in bigger steps.
static func spots(t: Terrain, eye: Vector3, reach: float, wide: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var had := PackedByteArray()
	had.resize(wide * wide)
	var ways := clampi(ceili(TAU * reach / 9.5), 64, 640)
	var rows := ceili(reach / CELL)
	for w in ways:
		var a := TAU * w / ways
		var dx := cos(a) * CELL
		var dz := sin(a) * CELL
		var solid := -INF
		var wood := -INF                      # the two steepest lines through trees: 20 m of forest block
		var wood2 := -INF
		for r in rows:
			var x := eye.x + dx * r
			var z := eye.z + dz * r
			if x < 0.0 or z < 0.0 or x >= t.size or z >= t.size:
				break
			var h := t.height(x, z)
			var b := t.building_at(x, z)
			var top := h if b < 0 else maxf(h, t.buildings[b].top)
			var d := maxf(CELL * r, 1.0)
			var line := ((top if b >= 0 else h + SightMap.TALL) - eye.y) / d
			if r <= 1 or (line >= solid and line >= wood2):
				var c := int(z / CELL) * wide + int(x / CELL)
				if had[c] == 0:
					had[c] = 1
					out.append(c)
			if r == 0:
				continue
			solid = maxf(solid, (top - eye.y) / d)
			if t.tree_at(x, z):
				var s := (h + Terrain.TREE_TOP - eye.y) / d
				if s > wood:
					wood2 = wood
					wood = s
				elif s > wood2:
					wood2 = s
	return out
