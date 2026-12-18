package main

IV := [8]u64{
	0x6a09e667f3bcc908, 0xbb67ae8584caa73b,
	0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
	0x510e527fade682d1, 0x9b05688c2b3e6c1f,
	0x1f83d9abfb41bd6b, 0x5be0cd19137e2179,
}

SIGMA := [12][16]u8{
	{ 0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15},
	{14, 10,  4,  8,  9, 15, 13,  6,  1, 12,  0,  2, 11,  7,  5,  3},
	{11,  8, 12,  0,  5,  2, 15, 13, 10, 14,  3,  6,  7,  1,  9,  4},
	{ 7,  9,  3,  1, 13, 12, 11, 14,  2,  6,  5, 10,  4,  0, 15,  8},
	{ 9,  0,  5,  7,  2,  4, 10, 15, 14,  1, 11, 12,  6,  8,  3, 13},
	{ 2, 12,  6, 10,  0, 11,  8,  3,  4, 13,  7,  5, 15, 14,  1,  9},
	{12,  5,  1, 15, 14, 13,  4, 10,  0,  7,  6,  3,  9,  2,  8, 11},
	{13, 11,  7, 14, 12,  1,  3,  9,  5,  0, 15,  4,  8,  6,  2, 10},
	{ 6, 15, 14,  9, 11,  3,  0,  8, 12,  2, 13,  7,  1,  4, 10,  5},
	{10,  2,  8,  4,  7,  6,  1,  5, 15, 11,  9, 14,  3, 12, 13,  0},
	{ 0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15},
	{14, 10,  4,  8,  9, 15, 13,  6,  1, 12,  0,  2, 11,  7,  5,  3},
}

Blake2b_Param :: struct {
	digest_length: u8,
	key_length:    u8,
	fanout:        u8,
	depth:         u8,
	leaf_length:   u32,
	node_offset:   u32,
	xof_length:    u32,
	node_depth:    u8,
	inner_length:  u8,
	salt:          [16]u8,
	personal:      [16]u8,
}

Blake2b_State :: struct {
	h:         [8]u64,
	t:         [2]u64,
	f:         [2]u64,
	buf:       [128]u8,
	buflen:    int,
	outlen:    u8,
	last_node: u8,
}

load64_le :: #force_inline proc "contextless" (b: []u8) -> u64 {
	return u64(b[0]) |
		(u64(b[1]) << 8) |
		(u64(b[2]) << 16) |
		(u64(b[3]) << 24) |
		(u64(b[4]) << 32) |
		(u64(b[5]) << 40) |
		(u64(b[6]) << 48) |
		(u64(b[7]) << 56)
}

store64_le :: #force_inline proc "contextless" (b: []u8, v: u64) {
	b[0] = u8(v)
	b[1] = u8(v >> 8)
	b[2] = u8(v >> 16)
	b[3] = u8(v >> 24)
	b[4] = u8(v >> 32)
	b[5] = u8(v >> 40)
	b[6] = u8(v >> 48)
	b[7] = u8(v >> 56)
}

rotr64 :: #force_inline proc "contextless" (x: u64, n: uint) -> u64 {
	return (x >> n) | (x << (64 - n))
}

g_mix :: #force_inline proc "contextless" (v: ^[16]u64, a, b, c, d: int, x, y: u64) {
	v[a] = v[a] + v[b] + x
	v[d] = rotr64(v[d] ~ v[a], 32)
	v[c] = v[c] + v[d]
	v[b] = rotr64(v[b] ~ v[c], 24)
	v[a] = v[a] + v[b] + y
	v[d] = rotr64(v[d] ~ v[a], 16)
	v[c] = v[c] + v[d]
	v[b] = rotr64(v[b] ~ v[c], 63)
}

blake2b_compress :: proc "contextless" (st: ^Blake2b_State, block: []u8) {
	m: [16]u64
	v: [16]u64

	for i in 0..<16 {
		m[i] = load64_le(block[i*8 : i*8+8])
	}
	for i in 0..<8 {
		v[i] = st.h[i]
		v[i + 8] = IV[i]
	}
	v[12] ~= st.t[0]
	v[13] ~= st.t[1]
	v[14] ~= st.f[0]
	v[15] ~= st.f[1]

	for r in 0..<12 {
		s := &SIGMA[r]
		g_mix(&v, 0, 4,  8, 12, m[s[0]],  m[s[1]])
		g_mix(&v, 1, 5,  9, 13, m[s[2]],  m[s[3]])
		g_mix(&v, 2, 6, 10, 14, m[s[4]],  m[s[5]])
		g_mix(&v, 3, 7, 11, 15, m[s[6]],  m[s[7]])
		g_mix(&v, 0, 5, 10, 15, m[s[8]],  m[s[9]])
		g_mix(&v, 1, 6, 11, 12, m[s[10]], m[s[11]])
		g_mix(&v, 2, 7,  8, 13, m[s[12]], m[s[13]])
		g_mix(&v, 3, 4,  9, 14, m[s[14]], m[s[15]])
	}

	for i in 0..<8 {
		st.h[i] ~= v[i] ~ v[i + 8]
	}
}

blake2b_inc_counter :: #force_inline proc "contextless" (st: ^Blake2b_State, inc: u64) {
	st.t[0] += inc
	if st.t[0] < inc {
		st.t[1] += 1
	}
}

blake2b_init_param :: proc "contextless" (st: ^Blake2b_State, p: ^Blake2b_Param) {
	for i in 0..<8 {
		st.h[i] = IV[i]
	}
	st.t = {0, 0}
	st.f = {0, 0}
	for i in 0..<128 {
		st.buf[i] = 0
	}
	st.buflen = 0
	st.outlen = p.digest_length
	st.last_node = 0

	pw: [8]u64
	pw[0] = u64(p.digest_length) |
		(u64(p.key_length) << 8) |
		(u64(p.fanout) << 16) |
		(u64(p.depth) << 24) |
		(u64(p.leaf_length) << 32)
	pw[1] = u64(p.node_offset) | (u64(p.xof_length) << 32)
	pw[2] = u64(p.node_depth) | (u64(p.inner_length) << 8)
	pw[3] = 0
	pw[4] = load64_le(p.salt[0:8])
	pw[5] = load64_le(p.salt[8:16])
	pw[6] = load64_le(p.personal[0:8])
	pw[7] = load64_le(p.personal[8:16])

	for i in 0..<8 {
		st.h[i] ~= pw[i]
	}
}

blake2b_init :: proc "contextless" (
	st: ^Blake2b_State,
	outlen: u8,
	key: []u8,
	salt: []u8,
	personal: []u8,
) {
	p: Blake2b_Param
	p.digest_length = outlen
	p.key_length = u8(len(key))
	p.fanout = 1
	p.depth = 1
	for i in 0..<min(len(salt), 16) {
		p.salt[i] = salt[i]
	}
	for i in 0..<min(len(personal), 16) {
		p.personal[i] = personal[i]
	}
	blake2b_init_param(st, &p)

	if len(key) > 0 {
		block: [128]u8
		for i in 0..<len(key) {
			block[i] = key[i]
		}
		blake2b_update(st, block[:])
	}
}

blake2b_update :: proc "contextless" (st: ^Blake2b_State, input: []u8) {
	if len(input) == 0 do return
	data := input
	left := st.buflen
	fill := 128 - left
	if len(data) > fill {
		st.buflen = 0
		for i in 0..<fill {
			st.buf[left + i] = data[i]
		}
		blake2b_inc_counter(st, 128)
		blake2b_compress(st, st.buf[:])
		data = data[fill:]
		for len(data) > 128 {
			blake2b_inc_counter(st, 128)
			blake2b_compress(st, data[:128])
			data = data[128:]
		}
	}
	for i in 0..<len(data) {
		st.buf[st.buflen + i] = data[i]
	}
	st.buflen += len(data)
}

blake2b_final :: proc "contextless" (st: ^Blake2b_State, out: []u8) {
	blake2b_inc_counter(st, u64(st.buflen))
	if st.last_node != 0 {
		st.f[1] = ~u64(0)
	}
	st.f[0] = ~u64(0)
	for i in st.buflen..<128 {
		st.buf[i] = 0
	}
	blake2b_compress(st, st.buf[:])

	full: [64]u8
	for i in 0..<8 {
		store64_le(full[i*8 : i*8+8], st.h[i])
	}
	n := int(st.outlen)
	for i in 0..<n {
		out[i] = full[i]
	}
}
