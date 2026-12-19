package main

import "core:simd"

MAX_INTS :: 4096
MAX_CTRL :: MAX_INTS / 4
MAX_DATA :: MAX_INTS * 4 + 32

g_shuffle_lut: [256]simd.u8x16
g_len_lut: [256]u8

init_streamvbyte_luts :: proc "contextless" () {
	for ctrl in 0 ..< 256 {
		mask_arr: [16]u8
		off := 0
		for lane in 0 ..< 4 {
			code := (ctrl >> uint(lane * 2)) & 3
			byte_len := code + 1
			for b in 0 ..< 4 {
				if b < byte_len {
					mask_arr[lane * 4 + b] = u8(off + b)
				} else {
					// Out-of-range (>= 16) forces 0 in Wasm i8x16.swizzle
					mask_arr[lane * 4 + b] = 0x80
				}
			}
			off += byte_len
		}
		g_shuffle_lut[ctrl] = transmute(simd.u8x16)mask_arr
		g_len_lut[ctrl] = u8(off)
	}
}

encode_len_code :: #force_inline proc "contextless" (v: u32) -> (u32, int) {
	if v < (1 << 8)  do return 0, 1
	if v < (1 << 16) do return 1, 2
	if v < (1 << 24) do return 2, 3
	return 3, 4
}

streamvbyte_encode :: proc "contextless" (
	input: []u32,
	ctrl_out: []u8,
	data_out: []u8,
) -> (ctrl_len: int, data_len: int) {
	n := len(input)
	groups := n / 4
	dpos := 0
	for g in 0 ..< groups {
		base := g * 4
		c0, l0 := encode_len_code(input[base + 0])
		c1, l1 := encode_len_code(input[base + 1])
		c2, l2 := encode_len_code(input[base + 2])
		c3, l3 := encode_len_code(input[base + 3])
		ctrl_out[g] = u8(c0 | (c1 << 2) | (c2 << 4) | (c3 << 6))

		vals := [4]u32{input[base + 0], input[base + 1], input[base + 2], input[base + 3]}
		lens := [4]int{l0, l1, l2, l3}
		for lane in 0 ..< 4 {
			v := vals[lane]
			l := lens[lane]
			for b in 0 ..< l {
				data_out[dpos] = u8(v >> uint(b * 8))
				dpos += 1
			}
		}
	}
	// Pad tail with 16 zero bytes for safe 16-byte SIMD loads
	for i in 0 ..< 16 {
		data_out[dpos + i] = 0
	}
	return groups, dpos
}

streamvbyte_decode_simd :: proc "contextless" (
	ctrl_in: []u8,
	data_in: []u8,
	count: int,
	out: []u32,
) -> int {
	groups := count / 4
	dpos := 0
	for g in 0 ..< groups {
		ctrl := ctrl_in[g]
		// Unaligned 16-byte load from packed byte stream
		raw := intrinsics_unaligned_load_u8x16(&data_in[dpos])
		// Core StreamVByte hardware i8x16.swizzle step
		decoded_bytes := simd.runtime_swizzle(raw, g_shuffle_lut[ctrl])
		decoded_u32 := transmute([4]u32)decoded_bytes
		base := g * 4
		out[base + 0] = decoded_u32[0]
		out[base + 1] = decoded_u32[1]
		out[base + 2] = decoded_u32[2]
		out[base + 3] = decoded_u32[3]
		dpos += int(g_len_lut[ctrl])
	}
	return dpos
}

intrinsics_unaligned_load_u8x16 :: #force_inline proc "contextless" (p: ^u8) -> simd.u8x16 {
	src := ([^]u8)(p)
	buf: [16]u8
	for i in 0 ..< 16 {
		buf[i] = src[i]
	}
	return transmute(simd.u8x16)buf
}
