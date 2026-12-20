package main

import "core:simd"

// IEEE 802.3 Ethernet CRC-32 (FCS-32) slicing-by-8 tables
g_crc_tables: [8][256]u32
g_crc_init: bool

init_crc32_tables :: proc "contextless" () {
	if g_crc_init do return
	poly :: u32(0xEDB88320)
	for i in 0 ..< 256 {
		c := u32(i)
		for _ in 0 ..< 8 {
			if (c & 1) != 0 {
				c = (c >> 1) ~ poly
			} else {
				c = c >> 1
			}
		}
		g_crc_tables[0][i] = c
	}
	for t in 1 ..< 8 {
		for i in 0 ..< 256 {
			prev := g_crc_tables[t - 1][i]
			g_crc_tables[t][i] = (prev >> 8) ~ g_crc_tables[0][prev & 0xFF]
		}
	}
	g_crc_init = true
}

// Fast slicing-by-8 IEEE 802.3 FCS-32 computation
fcs32_compute :: proc "contextless" (data: []u8) -> u32 {
	crc := u32(0xFFFFFFFF)
	i := 0
	n := len(data)
	for i + 8 <= n {
		lo := u32(data[i + 0]) | (u32(data[i + 1]) << 8) | (u32(data[i + 2]) << 16) | (u32(data[i + 3]) << 24)
		hi := u32(data[i + 4]) | (u32(data[i + 5]) << 8) | (u32(data[i + 6]) << 16) | (u32(data[i + 7]) << 24)
		crc ~= lo
		crc = g_crc_tables[7][(crc >> 0) & 0xFF] ~
		      g_crc_tables[6][(crc >> 8) & 0xFF] ~
		      g_crc_tables[5][(crc >> 16) & 0xFF] ~
		      g_crc_tables[4][(crc >> 24) & 0xFF] ~
		      g_crc_tables[3][(hi >> 0) & 0xFF] ~
		      g_crc_tables[2][(hi >> 8) & 0xFF] ~
		      g_crc_tables[1][(hi >> 16) & 0xFF] ~
		      g_crc_tables[0][(hi >> 24) & 0xFF]
		i += 8
	}
	for i < n {
		crc = (crc >> 8) ~ g_crc_tables[0][(crc ~ u32(data[i])) & 0xFF]
		i += 1
	}
	return ~crc
}

// SIMD128-accelerated 16-bit Internet checksum (RFC 1071) accumulation
inet_checksum_simd :: proc "contextless" (data: []u8, seed: u32 = 0) -> u16 {
	acc := seed
	n := len(data)
	i := 0

	// Process 16 bytes at a time via simd128: unpack 8 big-endian u16 pairs into u32x4 lanes
	vec_acc := simd.u32x4{0, 0, 0, 0}
	mask_hi := simd.u32x4{0x00FF00FF, 0x00FF00FF, 0x00FF00FF, 0x00FF00FF}
	for i + 16 <= n {
		raw := (^simd.u8x16)(&data[i])^
		words := transmute(simd.u32x4)raw
		// Each u32 lane holds 2 big-endian u16 values: bytes [0,1] and [2,3]
		b0 := simd.shl(words & mask_hi, simd.u32x4{8, 8, 8, 8})
		b1 := simd.shr(words, simd.u32x4{8, 8, 8, 8}) & mask_hi
		be := b0 | b1
		lo16 := be & simd.u32x4{0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF}
		hi16 := simd.shr(be, simd.u32x4{16, 16, 16, 16})
		vec_acc += lo16 + hi16
		i += 16
	}
	arr := transmute([4]u32)vec_acc
	acc += arr[0] + arr[1] + arr[2] + arr[3]

	for i + 2 <= n {
		acc += (u32(data[i]) << 8) | u32(data[i + 1])
		i += 2
	}
	if i < n {
		acc += u32(data[i]) << 8
	}
	for (acc >> 16) != 0 {
		acc = (acc & 0xFFFF) + (acc >> 16)
	}
	return u16(~acc & 0xFFFF)
}

// SIMD128 byte copy in 16-byte chunks
simd_memcpy :: proc "contextless" (dst: []u8, src: []u8, n: int) {
	i := 0
	for i + 16 <= n {
		v := (^simd.u8x16)(&src[i])^
		(^simd.u8x16)(&dst[i])^ = v
		i += 16
	}
	for i < n {
		dst[i] = src[i]
		i += 1
	}
}
