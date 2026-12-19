package main

g_tree: Octree
g_pal: Palette256
g_bufs: DitherBuffers
g_rgb: [FRAME_RGB_BYTES]u8
g_idx_dither: [FRAME_PIXELS]u8
g_idx_nearest: [FRAME_PIXELS]u8

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

synth_animation_frame :: proc "contextless" (rgb: ^[FRAME_RGB_BYTES]u8, frame_idx: int) {
	cx := 36 + frame_idx * 10
	cy := 28 + frame_idx * 5
	for y := 0; y < FRAME_H; y += 1 {
		for x := 0; x < FRAME_W; x += 1 {
			p := (y * FRAME_W + x) * 3
			// Static gradient backdrop in top-left quadrant exercises temporal reuse
			r := i32((x * 240) / FRAME_W)
			g := i32((y * 230) / FRAME_H)
			b := i32(64 + (((x + y) * 140) / (FRAME_W + FRAME_H)))

			// Moving lit sphere with smooth specular falloff
			dx := i32(x - cx)
			dy := i32(y - cy)
			d2 := dx * dx + dy * dy
			if d2 < 400 {
				spec := (400 - d2) >> 1
				r = clamp_i32(40 + spec + (dx * 3), 0, 255)
				g = clamp_i32(80 + (spec >> 1) - (dy * 2), 0, 255)
				b = clamp_i32(190 + (spec >> 2), 0, 255)
			}

			rgb[p + 0] = u8(clamp_i32(r, 0, 255))
			rgb[p + 1] = u8(clamp_i32(g, 0, 255))
			rgb[p + 2] = u8(clamp_i32(b, 0, 255))
		}
	}
}

verify_kat :: proc "contextless" () -> u64 {
	// 1. Solid uniform color -> 1 palette entry, zero dithering error
	for i := 0; i < FRAME_PIXELS; i += 1 {
		g_rgb[i * 3 + 0] = 92
		g_rgb[i * 3 + 1] = 164
		g_rgb[i * 3 + 2] = 211
	}
	octree_init(&g_tree)
	for i := 0; i < FRAME_PIXELS; i += 1 {
		octree_insert_color(&g_tree, 92, 164, 211, 256)
	}
	octree_build_palette(&g_tree, &g_pal, 256)
	if g_pal.count != 1 do return 0xDEAD0001
	if g_pal.colors[0][0] != 92 || g_pal.colors[0][1] != 164 || g_pal.colors[0][2] != 211 {
		return 0xDEAD0002
	}

	g_bufs.has_prev = false
	sq_err, _ := dither_floyd_steinberg_temporal(&g_bufs, &g_rgb, &g_pal, &g_idx_dither, FRAME_W, FRAME_H)
	if sq_err != 0 do return 0xDEAD0003

	// 2. Smooth 24-bit gradient reduced to 16 colors -> octree count <= 16 and indices valid
	synth_animation_frame(&g_rgb, 0)
	octree_init(&g_tree)
	for i := 0; i < FRAME_PIXELS; i += 1 {
		p := i * 3
		octree_insert_color(&g_tree, g_rgb[p], g_rgb[p + 1], g_rgb[p + 2], 16)
	}
	octree_build_palette(&g_tree, &g_pal, 16)
	if g_pal.count == 0 || g_pal.count > 16 do return 0xDEAD0004

	g_bufs.has_prev = false
	dither_err, _ := dither_floyd_steinberg_temporal(&g_bufs, &g_rgb, &g_pal, &g_idx_dither, FRAME_W, FRAME_H)
	near_err := quantize_nearest_only(&g_rgb, &g_pal, &g_idx_nearest, FRAME_W, FRAME_H)
	if dither_err == 0 || near_err == 0 do return 0xDEAD0005

	for i := 0; i < FRAME_PIXELS; i += 1 {
		if u16(g_idx_dither[i]) >= g_pal.count do return 0xDEAD0006
	}

	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	kat := verify_kat()
	if kat != 0 do return kat

	g_bufs.has_prev = false
	h: u64 = 14695981039346656037

	for f := 0; f < 4; f += 1 {
		synth_animation_frame(&g_rgb, f)

		// Rebuild 256-color octree palette on frame 0 and frame 2; reuse across adjacent frames
		if (f & 1) == 0 {
			octree_init(&g_tree)
			for i := 0; i < FRAME_PIXELS; i += 1 {
				p := i * 3
				octree_insert_color(&g_tree, g_rgb[p], g_rgb[p + 1], g_rgb[p + 2], 256)
			}
			octree_build_palette(&g_tree, &g_pal, 256)
		}

		if g_pal.count == 0 || g_pal.count > 256 do return 0xDEAD0010

		sq_err, reused := dither_floyd_steinberg_temporal(&g_bufs, &g_rgb, &g_pal, &g_idx_dither, FRAME_W, FRAME_H)
		h = fnv1a64_u64(h, u64(g_pal.count))
		h = fnv1a64_u64(h, sq_err)
		h = fnv1a64_u64(h, u64(reused))

		// Hash palette entries
		for c := 0; c < int(g_pal.count); c += 1 {
			packed := u64(g_pal.colors[c][0]) |
			          (u64(g_pal.colors[c][1]) << 8) |
			          (u64(g_pal.colors[c][2]) << 16)
			h = fnv1a64_u64(h, packed)
		}

		// Hash indexed frame bytes
		for i := 0; i < FRAME_PIXELS; i += 8 {
			word: u64 = 0
			for b := 0; b < 8; b += 1 {
				word |= u64(g_idx_dither[i + b]) << u32(b * 8)
			}
			h = fnv1a64_u64(h, word)
		}
	}

	return h
}
