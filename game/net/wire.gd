class_name Wire
## Compact binary form of inputs and snapshots.

const INPUT_SIZE := 22

static func blank_input() -> Dictionary:
	return {"throttle": 0.0, "steer": 0.0, "aim": Vector3(500, 0, 500), "fire": false, "shell": 0, "mg": false, "use": false, "repair": false, "walk": false, "jump": false, "view": 0, "stance": 0, "douse": false, "smoke": false}

static func pack_inputs(list: Array) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(list.size() * INPUT_SIZE)
	for i in list.size():
		var n: Dictionary = list[i]
		var o := i * INPUT_SIZE
		b.encode_u32(o, n.seq)
		b.encode_s8(o + 4, roundi(n.throttle * 100))
		b.encode_s8(o + 5, roundi(n.steer * 100))
		b.encode_u16(o + 6, int(n.fire) | n.shell << 1 | int(n.mg) << 3 | int(n.use) << 4 | int(n.repair) << 5 | int(n.walk) << 6 | n.stance << 7 | int(n.douse) << 9 | int(n.smoke) << 10 | int(n.jump) << 11)
		b.encode_float(o + 8, n.aim.x)
		b.encode_float(o + 12, n.aim.y)
		b.encode_float(o + 16, n.aim.z)
		b.encode_u16(o + 20, int(n.view) & 65535)          # the moment of the battle this player was looking at
	return b

## Returns [] if the data is malformed. Values are always clamped to legal ones.
static func unpack_inputs(b: PackedByteArray) -> Array:
	if b.is_empty() or b.size() % INPUT_SIZE != 0 or b.size() > INPUT_SIZE * 4:
		return []
	var out := []
	for o in range(0, b.size(), INPUT_SIZE):
		var aim := Vector3(b.decode_float(o + 8), b.decode_float(o + 12), b.decode_float(o + 16))
		if not aim.is_finite():
			return []
		var f := b.decode_u16(o + 6)
		out.append({"seq": b.decode_u32(o), "throttle": clampf(b.decode_s8(o + 4) / 100.0, -1, 1), "steer": clampf(b.decode_s8(o + 5) / 100.0, -1, 1),
			"fire": f & 1 == 1, "shell": mini(f >> 1 & 3, 2), "mg": f >> 3 & 1 == 1, "use": f >> 4 & 1 == 1, "repair": f >> 5 & 1 == 1, "walk": f >> 6 & 1 == 1,
			"stance": mini(f >> 7 & 3, 2), "douse": f >> 9 & 1 == 1, "smoke": f >> 10 & 1 == 1, "jump": f >> 11 & 1 == 1, "view": b.decode_u16(o + 20),
			"aim": aim.clamp(Vector3.ONE * -5000.0, Vector3.ONE * 5000.0)})
	return out

static func quantize(n: Dictionary) -> void:
	n.throttle = roundi(n.throttle * 100) / 100.0
	n.steer = roundi(n.steer * 100) / 100.0

const SELF_FLOATS := 20 + Defs.PARTS
const SELF_SIZE := SELF_FLOATS * 4 + 12

## work: [tank id, part, progress 0..1] of the repair under way, or []
static func pack_self(r: Rig, work: Array) -> PackedByteArray:
	var s := r.tank
	var d := r.driver
	var f := PackedFloat32Array([s.pos.x, s.pos.y, s.pos.z, s.yaw, s.vl, s.vr, s.turret, s.gun, s.reload, s.fire_time, s.still, d.pos.x, d.pos.y, d.pos.z, d.yaw, d.health, r.use_time, d.vel.x, d.vel.y, d.vel.z])
	f.append_array(s.hp)
	var b := f.to_byte_array()
	b.append_array(PackedByteArray([s.shells[0], s.shells[1], s.shells[2], s.shell_type, int(s.alive), s.mg_wait, d.stance, int(d.alive) | int(r.inside) << 1 | int(r.use_lock) << 2 | int(d.jump_lock) << 3,
		work[0] & 255 if work else 0, work[0] >> 8 if work else 0, work[1] if work else 255, roundi(work[2] * 255) if work else 0]))
	return b

## Returns [rig state for Rig.restore, work]
static func unpack_self(b: PackedByteArray) -> Array:
	var f := b.slice(0, SELF_FLOATS * 4).to_float32_array()
	var o := SELF_FLOATS * 4
	var tank := [Vector3(f[0], f[1], f[2]), f[3], f[4], f[5], f[6], f[7], f[8], PackedInt32Array([b[o], b[o + 1], b[o + 2]]), b[o + 3], f.slice(20), b[o + 4] == 1, f[9], f[10], b[o + 5]]
	var work := [] if b[o + 10] == 255 else [b[o + 8] | b[o + 9] << 8, b[o + 10], b[o + 11] / 255.0]
	return [[tank, Vector3(f[11], f[12], f[13]), f[14], b[o + 6], f[15], b[o + 7] & 1 == 1, b[o + 7] >> 1 & 1 == 1, f[16], b[o + 7] >> 2 & 1 == 1, Vector3(f[17], f[18], f[19]), b[o + 7] >> 3 & 1 == 1], work]

const OTHER_SIZE := 16

static func angle(a: float) -> int:
	return roundi(wrapf(a, 0, TAU) / TAU * 65535.0)

static func pack_other(b: PackedByteArray, r: Rig, mg: bool, size: float, gear := 0) -> void:
	var s := r.tank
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
	b.encode_u16(o + 12, s.part(Defs.TRACK_L) | s.part(Defs.TRACK_R) << 2 | s.part(Defs.GUN) << 4 | s.part(Defs.ENGINE) << 6 | int(s.fire_time >= 0.0) << 8 | int(s.alive) << 9
		| int(r.inside and r.driver.alive) << 10 | int(mg) << 11 | int(s.part(Defs.FUEL) != Defs.OK) << 12 | (clampi(ceili(s.condition() / 100.0 * 7.0), 1, 7) if s.alive else 0) << 13)
	b.encode_u16(o + 14, gear)

static func unpack_other(b: PackedByteArray, o: int, size: float) -> Dictionary:
	var f := b.decode_u16(o + 12)
	return {"id": b.decode_u16(o), "x": b.decode_u16(o + 2) / 65535.0 * size, "z": b.decode_u16(o + 4) / 65535.0 * size, "yaw": b.decode_u16(o + 6) / 65535.0 * TAU,
		"turret": b.decode_u16(o + 8) / 65535.0 * TAU, "gun": deg_to_rad(b.decode_s8(o + 10)), "speed": b.decode_s8(o + 11) / 5.0,
		"track_l": f & 3, "track_r": f >> 2 & 3, "gun_state": f >> 4 & 3, "engine": f >> 6 & 3, "burning": f >> 8 & 1 == 1, "alive": f >> 9 & 1 == 1,
		"manned": f >> 10 & 1 == 1, "mg": f >> 11 & 1 == 1, "leak": f >> 12 & 1 == 1, "health": (f >> 13 & 7) / 7.0, "gear": b.decode_u16(o + 14)}

const MAN_SIZE := 10

static func pack_man(b: PackedByteArray, r: Rig, working: bool, size: float, ground: float) -> void:
	var o := b.size()
	b.resize(o + MAN_SIZE)
	b.encode_u16(o, r.tank.id)
	b.encode_u16(o + 2, roundi(r.driver.pos.x / size * 65535.0))
	b.encode_u16(o + 4, roundi(r.driver.pos.z / size * 65535.0))
	b.encode_u8(o + 6, angle(r.driver.yaw) >> 8)
	b.encode_u8(o + 7, r.driver.stance | int(r.driver.moving) << 2 | int(working) << 3)
	b.encode_s8(o + 8, roundi(rad_to_deg(r.driver.pitch)))
	b.encode_u8(o + 9, clampi(roundi((r.driver.pos.y - ground) * 50.0), 0, 255))

static func unpack_man(b: PackedByteArray, o: int, size: float) -> Dictionary:
	var f := b[o + 7]
	return {"id": b.decode_u16(o), "x": b.decode_u16(o + 2) / 65535.0 * size, "z": b.decode_u16(o + 4) / 65535.0 * size, "yaw": b[o + 6] / 256.0 * TAU, "stance": mini(f & 3, 2), "moving": f >> 2 & 1 == 1, "working": f >> 3 & 1 == 1, "pitch": deg_to_rad(b.decode_s8(o + 8)), "lift": b[o + 9] / 50.0}
