package main

g_input: [MAX_INTS]u32
g_deltas: [MAX_INTS]u32
g_decoded: [MAX_INTS]u32
g_ctrl: [MAX_CTRL]u8
g_data: [MAX_DATA]u8

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

xorshift32 :: proc "contextless" (x: u32) -> u32 {
	s := x
	s ~= s << 13
	s ~= s >> 17
	s ~= s << 5
	return s
}

synthesize_corpus :: proc "contextless" (n: int, variant: int) {
	rng := u32(0x2468ACE1) ~ (u32(variant) * u32(0x9E3779B9))
	acc: u32 = 100
	for i in 0 ..< n {
		rng = xorshift32(rng)
		if variant == 0 {
			// Mixed 1/2/3/4-byte integers covering all 256 control-byte combinations
			cls := (i + int(rng & 3)) & 3
			switch cls {
			case 0:
				g_input[i] = rng & 0xFF
			case 1:
				g_input[i] = 256 + (rng & 0xFFFF)
			case 2:
				g_input[i] = 65536 + (rng & 0xFFFFFF)
			case:
				g_input[i] = (1 << 24) | (rng & 0x7FFFFFFF)
			}
		} else if variant == 1 {
			// Monotonic docIDs for delta + StreamVByte
			gap := 1 + (rng & 63)
			if (rng & 127) == 0 {
				gap += (rng >> 8) & 0xFFFF
			}
			acc += gap
			g_input[i] = acc
		} else {
			// Zipf-like term frequencies & ZigZag signed residuals
			signed_val := i32(rng & 511) - 256
			if (i & 15) == 0 {
				signed_val *= 400
			}
			g_input[i] = u32((signed_val << 1) ~ (signed_val >> 31))
		}
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	init_streamvbyte_luts()
	h: u64 = 14695981039346656037
	n :: MAX_INTS

	for variant in 0 ..< 3 {
		synthesize_corpus(n, variant)

		if variant == 1 {
			// Delta-encode sorted docIDs before StreamVByte
			prev: u32 = 0
			for i in 0 ..< n {
				g_deltas[i] = g_input[i] - prev
				prev = g_input[i]
			}
			ctrl_len, data_len := streamvbyte_encode(g_deltas[:n], g_ctrl[:], g_data[:])
			h = fnv1a64_u64(h, u64(ctrl_len))
			h = fnv1a64_u64(h, u64(data_len))
			for i in 0 ..< ctrl_len {
				h = fnv1a64_u64(h, u64(g_ctrl[i]))
			}
			for i in 0 ..< data_len {
				h = fnv1a64_u64(h, u64(g_data[i]))
			}
			dec_bytes := streamvbyte_decode_simd(g_ctrl[:ctrl_len], g_data[:], n, g_decoded[:n])
			if dec_bytes != data_len do return 0xDEAD0001
			// Prefix-sum back to docIDs
			run: u32 = 0
			for i in 0 ..< n {
				run += g_decoded[i]
				if run != g_input[i] do return 0xDEAD0002
				h = fnv1a64_u64(h, u64(run))
			}
		} else {
			ctrl_len, data_len := streamvbyte_encode(g_input[:n], g_ctrl[:], g_data[:])
			h = fnv1a64_u64(h, u64(ctrl_len))
			h = fnv1a64_u64(h, u64(data_len))
			for i in 0 ..< ctrl_len {
				h = fnv1a64_u64(h, u64(g_ctrl[i]))
			}
			for i in 0 ..< data_len {
				h = fnv1a64_u64(h, u64(g_data[i]))
			}
			dec_bytes := streamvbyte_decode_simd(g_ctrl[:ctrl_len], g_data[:], n, g_decoded[:n])
			if dec_bytes != data_len do return 0xDEAD0003
			for i in 0 ..< n {
				if g_decoded[i] != g_input[i] do return 0xDEAD0004
				h = fnv1a64_u64(h, u64(g_decoded[i]))
			}
		}
	}

	return h
}
