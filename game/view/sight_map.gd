class_name SightMap
extends Node
## Works out which ground the player can see and darkens the rest in every scenery shader.
## The result is a picture in polar form: one column for each direction, one row for each 4 m.
## It follows the server's rule in Terrain.line_of_sight, for a tank standing on each spot.

const WAYS := 512
const STEP := 4.0
const TALL := 2.4                 # height of the target above the ground
const BLEND_S := 0.25

var terrain: Terrain
var task := -1
var result: PackedByteArray
var asked: Array = []             # [eye, range] of the task under way
var blend := 1.0

func _ready() -> void:
	off()

func _exit_tree() -> void:
	if task >= 0:
		WorkerThreadPool.wait_for_task_completion(task)
		task = -1
	off()

func off() -> void:
	for k: String in ["sight_now", "sight_before"]:
		RenderingServer.global_shader_parameter_set(k, Vector4.ZERO)

## Call every frame. `reach` 0 = nothing is hidden.
func follow(eye: Vector3, reach: float, dt: float) -> void:
	if reach <= 0.0:
		off()
		asked = []
		return
	blend = minf(1.0, blend + dt / BLEND_S)
	RenderingServer.global_shader_parameter_set("sight_blend", blend)
	if task >= 0:
		if not WorkerThreadPool.is_task_completed(task):
			return
		WorkerThreadPool.wait_for_task_completion(task)
		task = -1
		if asked:
			_show()
	since += dt
	if blend >= 1.0 and (since > 3.0 or eye.distance_to(_spot_eye) > 0.7 or absf(reach - _spot.z) > 1.0):      # nothing new while standing still
		since = 0.0
		_spot_eye = eye
		asked = [eye, reach]
		task = WorkerThreadPool.add_task(func() -> void: result = sweep(terrain, eye, reach))

var _pictures: Array[ImageTexture] = [null, null]
var _spot := Vector4.ZERO
var _spot_eye := Vector3.INF
var since := 0.0

func _show() -> void:
	var rows := result.size() / WAYS
	_pictures = [_pictures[1], ImageTexture.create_from_image(Image.create_from_data(WAYS, rows, false, Image.FORMAT_R8, result))]
	var now := Vector4(asked[0].x, asked[0].z, asked[1], rows)
	if _pictures[0] == null or _spot == Vector4.ZERO or Vector2(_spot.x - now.x, _spot.y - now.y).length() > 40.0:
		_pictures[0] = _pictures[1]       # the first one, or a jump to another tank: no blending
		_spot = now
	RenderingServer.global_shader_parameter_set("sight_picture_before", _pictures[0])
	RenderingServer.global_shader_parameter_set("sight_before", _spot)
	RenderingServer.global_shader_parameter_set("sight_picture_now", _pictures[1])
	RenderingServer.global_shader_parameter_set("sight_now", now)
	RenderingServer.global_shader_parameter_set("sight_blend", 0.0)
	_spot = now
	blend = 0.0

## 255 = seen. Runs on a worker thread and only reads the terrain.
static func sweep(t: Terrain, eye: Vector3, reach: float) -> PackedByteArray:
	var rows := maxi(2, ceili(reach / STEP) + 1)
	var out := PackedByteArray()
	out.resize(rows * WAYS)
	for w in WAYS:
		var a := TAU * (w + 0.5) / WAYS
		var dx := cos(a) * STEP
		var dz := sin(a) * STEP
		var solid := -INF                     # steepest line of sight blocked by ground or a building
		var w0 := -INF                        # the four steepest lines through trees: four steps of forest block
		var w1 := -INF
		var w2 := -INF
		var w3 := -INF
		out[w] = 255
		for r in range(1, rows):
			var x := eye.x + dx * r
			var z := eye.z + dz * r
			if x < 0.0 or z < 0.0 or x > t.size or z > t.size:
				break
			var d := STEP * r
			var h := t.height(x, z)
			var top := h
			var b := t.building_at(x, z)
			if b >= 0:
				top = maxf(h, t.buildings[b].top)
			var line := ((top if b >= 0 else h + TALL) - eye.y) / d
			if line >= solid and line >= w3:
				out[r * WAYS + w] = 255
			solid = maxf(solid, (top - eye.y) / d)
			if t.tree_at(x, z):
				var s := (h + Terrain.TREE_TOP - eye.y) / d
				if s > w0:
					w3 = w2; w2 = w1; w1 = w0; w0 = s
				elif s > w1:
					w3 = w2; w2 = w1; w1 = s
				elif s > w2:
					w3 = w2; w2 = s
				elif s > w3:
					w3 = s
	return out
