package main

g_tia: Tia

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for b in 0 ..< 8 {
		acc ~= (v >> u64(b * 8)) & 0xff
		acc *= 0x100000001b3
	}
	return acc
}

@(export)
benchmark :: proc "c" () -> u64 {
	tia_reset(&g_tia)

	h: u64 = 0xcbf29ce484222325
	for frame in 0 ..< 6 {
		cx := run_frame_kernel(&g_tia, frame)
		h = fnv1a64_u64(h, cx)

		// Hash packed 64-bit chunks of the 160x192 rendered NTSC framebuffer
		i := 0
		for i < FRAME_W * FRAME_H {
			w: u64 = 0
			for b in 0 ..< 8 {
				w |= u64(g_tia.fb[i + b]) << u64(b * 8)
			}
			h = fnv1a64_u64(h, w)
			i += 8
		}
	}

	if g_tia.total_cx_hits == 0 {
		return 0
	}
	h = fnv1a64_u64(h, u64(g_tia.total_cx_hits))
	return h
}
