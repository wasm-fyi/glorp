package main

import "core:simd"

U32x4 :: #simd[4]u32

Hash256 :: struct {
	w: [8]u32,
}

HASH_ZERO :: Hash256{}

BLAKE2S_IV := [8]u32{
	0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
	0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
}

BLAKE2S_SIGMA := [10][16]u8{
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
}

rotr32_x4 :: #force_inline proc "contextless" (v: U32x4, r: u32) -> U32x4 {
	return simd.shr(v, U32x4{r, r, r, r}) | simd.shl(v, U32x4{32 - r, 32 - r, 32 - r, 32 - r})
}

blake2s_compress :: proc "contextless" (h: ^[8]u32, m: ^[16]u32, t: u64, last: bool) {
	row0 := U32x4{h[0], h[1], h[2], h[3]}
	row1 := U32x4{h[4], h[5], h[6], h[7]}
	row2 := U32x4{BLAKE2S_IV[0], BLAKE2S_IV[1], BLAKE2S_IV[2], BLAKE2S_IV[3]}
	row3 := U32x4{
		BLAKE2S_IV[4] ~ u32(t & 0xFFFFFFFF),
		BLAKE2S_IV[5] ~ u32(t >> 32),
		last ? (BLAKE2S_IV[6] ~ 0xFFFFFFFF) : BLAKE2S_IV[6],
		BLAKE2S_IV[7],
	}

	for r in 0..<10 {
		s := &BLAKE2S_SIGMA[r]
		// Column step
		mx := U32x4{m[s[0]], m[s[2]], m[s[4]], m[s[6]]}
		my := U32x4{m[s[1]], m[s[3]], m[s[5]], m[s[7]]}

		row0 = row0 + row1 + mx
		row3 = rotr32_x4(row3 ~ row0, 16)
		row2 = row2 + row3
		row1 = rotr32_x4(row1 ~ row2, 12)
		row0 = row0 + row1 + my
		row3 = rotr32_x4(row3 ~ row0, 8)
		row2 = row2 + row3
		row1 = rotr32_x4(row1 ~ row2, 7)

		// Diagonalize rows 1, 2, 3
		row1 = simd.shuffle(row1, row1, 1, 2, 3, 0)
		row2 = simd.shuffle(row2, row2, 2, 3, 0, 1)
		row3 = simd.shuffle(row3, row3, 3, 0, 1, 2)

		mx2 := U32x4{m[s[8]], m[s[10]], m[s[12]], m[s[14]]}
		my2 := U32x4{m[s[9]], m[s[11]], m[s[13]], m[s[15]]}

		row0 = row0 + row1 + mx2
		row3 = rotr32_x4(row3 ~ row0, 16)
		row2 = row2 + row3
		row1 = rotr32_x4(row1 ~ row2, 12)
		row0 = row0 + row1 + my2
		row3 = rotr32_x4(row3 ~ row0, 8)
		row2 = row2 + row3
		row1 = rotr32_x4(row1 ~ row2, 7)

		// Un-diagonalize
		row1 = simd.shuffle(row1, row1, 3, 0, 1, 2)
		row2 = simd.shuffle(row2, row2, 2, 3, 0, 1)
		row3 = simd.shuffle(row3, row3, 1, 2, 3, 0)
	}

	init0 := U32x4{h[0], h[1], h[2], h[3]}
	init1 := U32x4{h[4], h[5], h[6], h[7]}
	out0 := init0 ~ row0 ~ row2
	out1 := init1 ~ row1 ~ row3
	a0 := simd.to_array(out0)
	a1 := simd.to_array(out1)
	h[0], h[1], h[2], h[3] = a0[0], a0[1], a0[2], a0[3]
	h[4], h[5], h[6], h[7] = a1[0], a1[1], a1[2], a1[3]
}

blake2s_words :: proc "contextless" (words: []u32, domain_tag: u32) -> Hash256 {
	h: [8]u32
	for i in 0..<8 {
		h[i] = BLAKE2S_IV[i]
	}
	h[0] ~= 0x01010020 // outlen=32, keylen=0, fanout=1, depth=1
	h[1] ~= domain_tag

	n := len(words)
	if n == 0 {
		m: [16]u32
		blake2s_compress(&h, &m, 0, true)
		return Hash256{w = h}
	}

	pos := 0
	total_bytes: u64 = 0
	for pos < n {
		m: [16]u32
		rem := n - pos
		take := rem > 16 ? 16 : rem
		for i in 0..<take {
			m[i] = words[pos + i]
		}
		pos += take
		total_bytes += u64(take * 4)
		blake2s_compress(&h, &m, total_bytes, pos >= n)
	}
	return Hash256{w = h}
}

blake2s_pair :: #force_inline proc "contextless" (left, right: Hash256) -> Hash256 {
	h: [8]u32
	for i in 0..<8 {
		h[i] = BLAKE2S_IV[i]
	}
	h[0] ~= 0x01010020
	m: [16]u32
	for i in 0..<8 {
		m[i] = left.w[i]
		m[8 + i] = right.w[i]
	}
	blake2s_compress(&h, &m, 64, true)
	return Hash256{w = h}
}

hash_equal :: #force_inline proc "contextless" (a, b: Hash256) -> bool {
	va := U32x4{a.w[0], a.w[1], a.w[2], a.w[3]}
	vb := U32x4{b.w[0], b.w[1], b.w[2], b.w[3]}
	vc := U32x4{a.w[4], a.w[5], a.w[6], a.w[7]}
	vd := U32x4{b.w[4], b.w[5], b.w[6], b.w[7]}
	d0 := simd.reduce_or(va ~ vb)
	d1 := simd.reduce_or(vc ~ vd)
	return (d0 | d1) == 0
}

hash_to_u64 :: #force_inline proc "contextless" (h: Hash256) -> u64 {
	acc: u64 = 14695981039346656037
	for i in 0..<8 {
		acc ~= u64(h.w[i])
		acc *= 1099511628211
	}
	return acc
}
