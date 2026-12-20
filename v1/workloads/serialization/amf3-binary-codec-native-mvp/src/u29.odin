package main

import "core:simd"

write_u8 :: proc "contextless" (buf: []u8, pos: ^u32, v: u8) -> bool {
	if pos^ >= u32(len(buf)) {
		return false
	}
	buf[pos^] = v
	pos^ += 1
	return true
}

read_u8 :: proc "contextless" (buf: []u8, pos: ^u32) -> (u8, bool) {
	if pos^ >= u32(len(buf)) {
		return 0, false
	}
	v := buf[pos^]
	pos^ += 1
	return v, true
}

// AMF3 U29 variable-length integer encoder (1..4 bytes, 29 significant bits)
write_u29 :: proc "contextless" (buf: []u8, pos: ^u32, val_in: u32) -> bool {
	v := val_in & 0x1FFFFFFF
	if v < 0x80 {
		return write_u8(buf, pos, u8(v))
	} else if v < 0x4000 {
		ok := write_u8(buf, pos, u8((v >> 7) | 0x80))
		return ok && write_u8(buf, pos, u8(v & 0x7F))
	} else if v < 0x200000 {
		ok := write_u8(buf, pos, u8((v >> 14) | 0x80))
		ok = ok && write_u8(buf, pos, u8(((v >> 7) & 0x7F) | 0x80))
		return ok && write_u8(buf, pos, u8(v & 0x7F))
	} else {
		ok := write_u8(buf, pos, u8((v >> 22) | 0x80))
		ok = ok && write_u8(buf, pos, u8(((v >> 15) & 0x7F) | 0x80))
		ok = ok && write_u8(buf, pos, u8(((v >> 8) & 0x7F) | 0x80))
		return ok && write_u8(buf, pos, u8(v & 0xFF))
	}
}

read_u29 :: proc "contextless" (buf: []u8, pos: ^u32) -> (u32, bool) {
	b0, ok0 := read_u8(buf, pos)
	if !ok0 { return 0, false }
	if b0 < 0x80 { return u32(b0), true }

	b1, ok1 := read_u8(buf, pos)
	if !ok1 { return 0, false }
	if b1 < 0x80 { return (u32(b0 & 0x7F) << 7) | u32(b1), true }

	b2, ok2 := read_u8(buf, pos)
	if !ok2 { return 0, false }
	if b2 < 0x80 { return (u32(b0 & 0x7F) << 14) | (u32(b1 & 0x7F) << 7) | u32(b2), true }

	b3, ok3 := read_u8(buf, pos)
	if !ok3 { return 0, false }
	return (u32(b0 & 0x7F) << 22) | (u32(b1 & 0x7F) << 15) | (u32(b2 & 0x7F) << 8) | u32(b3), true
}

u29_to_i29 :: proc "contextless" (u: u32) -> i32 {
	s := i32(u << 3)
	return s >> 3
}

write_be_u32 :: proc "contextless" (buf: []u8, pos: ^u32, v: u32) -> bool {
	if pos^ + 4 > u32(len(buf)) { return false }
	p := pos^
	buf[p + 0] = u8((v >> 24) & 0xFF)
	buf[p + 1] = u8((v >> 16) & 0xFF)
	buf[p + 2] = u8((v >> 8) & 0xFF)
	buf[p + 3] = u8(v & 0xFF)
	pos^ = p + 4
	return true
}

read_be_u32 :: proc "contextless" (buf: []u8, pos: ^u32) -> (u32, bool) {
	if pos^ + 4 > u32(len(buf)) { return 0, false }
	p := pos^
	v := (u32(buf[p]) << 24) | (u32(buf[p + 1]) << 16) | (u32(buf[p + 2]) << 8) | u32(buf[p + 3])
	pos^ = p + 4
	return v, true
}

write_be_f64 :: proc "contextless" (buf: []u8, pos: ^u32, f: f64) -> bool {
	if pos^ + 8 > u32(len(buf)) { return false }
	bits := transmute(u64)f
	p := pos^
	for i: u32 = 0; i < 8; i += 1 {
		buf[p + i] = u8((bits >> (56 - i * 8)) & 0xFF)
	}
	pos^ = p + 8
	return true
}

read_be_f64 :: proc "contextless" (buf: []u8, pos: ^u32) -> (f64, bool) {
	if pos^ + 8 > u32(len(buf)) { return 0, false }
	p := pos^
	bits: u64 = 0
	for i: u32 = 0; i < 8; i += 1 {
		bits = (bits << 8) | u64(buf[p + i])
	}
	pos^ = p + 8
	return transmute(f64)bits, true
}

// SIMD128 16-byte chunk equality comparison
simd_bytes_equal :: proc "contextless" (a: []u8, b: []u8) -> bool {
	if len(a) != len(b) { return false }
	n := len(a)
	i := 0
	for i + 16 <= n {
		va := (cast(^#simd[16]u8)&a[i])^
		vb := (cast(^#simd[16]u8)&b[i])^
		eq := simd.lanes_eq(va, vb)
		if simd.reduce_min(eq) == 0 {
			return false
		}
		i += 16
	}
	for i < n {
		if a[i] != b[i] { return false }
		i += 1
	}
	return true
}

// SIMD128 4-lane i32 digest mixer for Vector.<int> / Vector.<uint>
simd_i32_digest :: proc "contextless" (elems: []i32) -> u64 {
	acc := #simd[4]i32{0x13572468, 0x24681357, 0x369CF012, 0x48BF1029}
	k   := #simd[4]i32{0x1000193, 0x01000193, 0x5bd1e995, 0x27d4eb2d}
	n := len(elems)
	i := 0
	for i + 4 <= n {
		v := (cast(^#simd[4]i32)&elems[i])^
		acc = (acc ~ v) * k
		i += 4
	}
	lanes := transmute([4]i32)acc
	h: u64 = u64(u32(lanes[0])) | (u64(u32(lanes[1])) << 32)
	h ~= u64(u32(lanes[2])) ~ (u64(u32(lanes[3])) << 17)
	for i < n {
		h ~= u64(u32(elems[i]))
		h *= 0x100000001b3
		i += 1
	}
	return h
}
