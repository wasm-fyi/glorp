package main

ByteReader :: struct {
	buf: []u8,
	pos: int,
}

ByteWriter :: struct {
	buf: []u8,
	pos: int,
}

br_rem :: proc "contextless" (r: ^ByteReader) -> int {
	return len(r.buf) - r.pos
}

br_read_u8 :: proc "contextless" (r: ^ByteReader) -> (u8, bool) {
	if r.pos >= len(r.buf) do return 0, false
	v := r.buf[r.pos]
	r.pos += 1
	return v, true
}

br_read_i8 :: proc "contextless" (r: ^ByteReader) -> (i8, bool) {
	b, ok := br_read_u8(r)
	return i8(b), ok
}

br_read_u16_le :: proc "contextless" (r: ^ByteReader) -> (u16, bool) {
	if r.pos + 2 > len(r.buf) do return 0, false
	v := u16(r.buf[r.pos]) | (u16(r.buf[r.pos + 1]) << 8)
	r.pos += 2
	return v, true
}

br_read_u32_le :: proc "contextless" (r: ^ByteReader) -> (u32, bool) {
	if r.pos + 4 > len(r.buf) do return 0, false
	v := u32(r.buf[r.pos]) |
	     (u32(r.buf[r.pos + 1]) << 8) |
	     (u32(r.buf[r.pos + 2]) << 16) |
	     (u32(r.buf[r.pos + 3]) << 24)
	r.pos += 4
	return v, true
}

br_read_uleb :: proc "contextless" (r: ^ByteReader) -> (u32, bool) {
	res: u32 = 0
	shift: u32 = 0
	for i := 0; i < 5; i += 1 {
		b, ok := br_read_u8(r)
		if !ok do return 0, false
		res |= u32(b & 0x7F) << shift
		if (b & 0x80) == 0 do return res, true
		shift += 7
	}
	return 0, false
}

br_read_sleb :: proc "contextless" (r: ^ByteReader) -> (i32, bool) {
	res: i32 = 0
	shift: u32 = 0
	b: u8 = 0
	for i := 0; i < 5; i += 1 {
		ok: bool
		b, ok = br_read_u8(r)
		if !ok do return 0, false
		res |= i32(b & 0x7F) << shift
		shift += 7
		if (b & 0x80) == 0 {
			if shift < 32 && (b & 0x40) != 0 {
				res |= (~i32(0)) << shift
			}
			return res, true
		}
	}
	return 0, false
}

br_read_cstr_hash :: proc "contextless" (r: ^ByteReader) -> (u32, u64, bool) {
	start := r.pos
	h: u64 = 14695981039346656037
	for r.pos < len(r.buf) {
		c := r.buf[r.pos]
		r.pos += 1
		if c == 0 {
			return u32(r.pos - start - 1), h, true
		}
		h ~= u64(c)
		h *= 1099511628211
	}
	return 0, 0, false
}

bw_u8 :: proc "contextless" (w: ^ByteWriter, v: u8) {
	if w.pos < len(w.buf) {
		w.buf[w.pos] = v
		w.pos += 1
	}
}

bw_u16_le :: proc "contextless" (w: ^ByteWriter, v: u16) {
	bw_u8(w, u8(v & 0xFF))
	bw_u8(w, u8((v >> 8) & 0xFF))
}

bw_u32_le :: proc "contextless" (w: ^ByteWriter, v: u32) {
	bw_u8(w, u8(v & 0xFF))
	bw_u8(w, u8((v >> 8) & 0xFF))
	bw_u8(w, u8((v >> 16) & 0xFF))
	bw_u8(w, u8((v >> 24) & 0xFF))
}

bw_patch_u32_le :: proc "contextless" (w: ^ByteWriter, at: int, v: u32) {
	if at + 4 <= len(w.buf) {
		w.buf[at + 0] = u8(v & 0xFF)
		w.buf[at + 1] = u8((v >> 8) & 0xFF)
		w.buf[at + 2] = u8((v >> 16) & 0xFF)
		w.buf[at + 3] = u8((v >> 24) & 0xFF)
	}
}

bw_uleb :: proc "contextless" (w: ^ByteWriter, val: u32) {
	v := val
	for {
		b := u8(v & 0x7F)
		v >>= 7
		if v != 0 do b |= 0x80
		bw_u8(w, b)
		if v == 0 do break
	}
}

bw_sleb :: proc "contextless" (w: ^ByteWriter, val: i32) {
	v := val
	for {
		b := u8(v & 0x7F)
		v >>= 7
		more := !((v == 0 && (b & 0x40) == 0) || (v == -1 && (b & 0x40) != 0))
		if more do b |= 0x80
		bw_u8(w, b)
		if !more do break
	}
}

bw_cstr :: proc "contextless" (w: ^ByteWriter, s: string) {
	for i := 0; i < len(s); i += 1 {
		bw_u8(w, s[i])
	}
	bw_u8(w, 0)
}
