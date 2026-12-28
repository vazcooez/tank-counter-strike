class_name Wire
## Compact binary form of inputs and snapshots.

const INPUT_SIZE := 19

static func pack_inputs(list: Array) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(list.size() * INPUT_SIZE)
	for i in list.size():
		var n: Dictionary = list[i]
		var o := i * INPUT_SIZE
		b.encode_u32(o, n.seq)
		b.encode_s8(o + 4, roundi(n.throttle * 100))
		b.encode_s8(o + 5, roundi(n.steer * 100))
		b.encode_u8(o + 6, int(n.fire) | n.shell << 1)
		b.encode_float(o + 7, n.aim.x)
		b.encode_float(o + 11, n.aim.y)
		b.encode_float(o + 15, n.aim.z)
	return b

## Returns [] if the data is malformed. Values are always clamped to legal ones.
static func unpack_inputs(b: PackedByteArray) -> Array:
	if b.is_empty() or b.size() % INPUT_SIZE != 0 or b.size() > INPUT_SIZE * 4:
		return []
	var out := []
	for o in range(0, b.size(), INPUT_SIZE):
		var aim := Vector3(b.decode_float(o + 7), b.decode_float(o + 11), b.decode_float(o + 15))
		if not aim.is_finite():
			return []
		out.append({"seq": b.decode_u32(o), "throttle": clampf(b.decode_s8(o + 4) / 100.0, -1, 1), "steer": clampf(b.decode_s8(o + 5) / 100.0, -1, 1),
			"fire": b.decode_u8(o + 6) & 1 == 1, "shell": clampi(b.decode_u8(o + 6) >> 1, 0, 2), "aim": aim.clamp(Vector3.ONE * -5000.0, Vector3.ONE * 5000.0)})
	return out

static func quantize(n: Dictionary) -> void:
	n.throttle = roundi(n.throttle * 100) / 100.0
	n.steer = roundi(n.steer * 100) / 100.0

static func pack_self(s: TankSim) -> PackedByteArray:
	var f := PackedFloat32Array([s.pos.x, s.pos.y, s.pos.z, s.yaw, s.vl, s.vr, s.turret, s.gun, s.reload, s.fire_time])
	f.append_array(s.hp)
	var b := f.to_byte_array()
	b.append_array(PackedByteArray([s.shells[0], s.shells[1], s.shells[2], s.shell_type, int(s.alive)]))
	return b

const SELF_SIZE := (10 + Defs.PARTS) * 4 + 5

static func unpack_self(b: PackedByteArray) -> Array:
	var f := b.slice(0, SELF_SIZE - 5).to_float32_array()
	var o := SELF_SIZE - 5
	return [Vector3(f[0], f[1], f[2]), f[3], f[4], f[5], f[6], f[7], f[8], PackedInt32Array([b[o], b[o + 1], b[o + 2]]), b[o + 3], f.slice(10), b[o + 4] == 1, f[9]]

const OTHER_SIZE := 14

static func angle(a: float) -> int:
	return roundi(wrapf(a, 0, TAU) / TAU * 65535.0)

static func pack_other(b: PackedByteArray, s: TankSim, size: float) -> void:
	var o := b.size()
	b.resize(o + OTHER_SIZE)
	b.encode_u16(o, s.id)
	b.encode_u16(o + 2, roundi(s.pos.x / size * 65535.0))
	b.encode_u16(o + 4, roundi(s.pos.z / size * 65535.0))
	b.encode_u16(o + 6, angle(s.yaw))
	b.encode_u16(o + 8, angle(s.turret))
	b.encode_s8(o + 10, roundi(rad_to_deg(s.gun)))
	b.encode_s8(o + 11, clampi(roundi(s.speed() * 5.0), -127, 127))
	# what others can see from outside
	b.encode_u16(o + 12, s.part(Defs.TRACK_L) | s.part(Defs.TRACK_R) << 2 | s.part(Defs.GUN) << 4 | s.part(Defs.ENGINE) << 6 | int(s.fire_time >= 0.0) << 8 | int(s.alive) << 9)

static func unpack_other(b: PackedByteArray, o: int, size: float) -> Dictionary:
	var f := b.decode_u16(o + 12)
	return {"id": b.decode_u16(o), "x": b.decode_u16(o + 2) / 65535.0 * size, "z": b.decode_u16(o + 4) / 65535.0 * size, "yaw": b.decode_u16(o + 6) / 65535.0 * TAU,
		"turret": b.decode_u16(o + 8) / 65535.0 * TAU, "gun": deg_to_rad(b.decode_s8(o + 10)), "speed": b.decode_s8(o + 11) / 5.0,
		"track_l": f & 3, "track_r": f >> 2 & 3, "gun_state": f >> 4 & 3, "engine": f >> 6 & 3, "burning": f >> 8 & 1 == 1, "alive": f >> 9 & 1 == 1}
