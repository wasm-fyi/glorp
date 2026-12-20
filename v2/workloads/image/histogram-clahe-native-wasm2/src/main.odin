package main

g_ctx: ClaheContext

fnv1a64_u8 :: proc "contextless" (h: u64, b: u8) -> u64 {
	return (h ~ u64(b)) * 0x100000001b3
}

fnv1a64_u32 :: proc "contextless" (h: u64, v: u32) -> u64 {
	acc := h
	for s: u32 = 0; s < 32; s += 8 {
		acc = fnv1a64_u8(acc, u8((v >> s) & 0xFF))
	}
	return acc
}

verify_kat :: proc "contextless" () -> bool {
	// 1. Flat constant image (64x64): all pixels have luma=100; CDFs must be monotonically non-decreasing.
	w: u32 = 64
	h: u32 = 64
	for i: u32 = 0; i < w*h; i += 1 {
		g_ctx.luma_in[i] = 100
	}
	clahe_luma(&g_ctx, w, h, 2*256)
	for t: u32 = 0; t < NUM_TILES; t += 1 {
		base := t * HIST_BINS
		for b: u32 = 1; b < HIST_BINS; b += 1 {
			if g_ctx.cdfs[base+b] < g_ctx.cdfs[base+b-1] {
				return false
			}
		}
	}

	// 2. Low-contrast dark diagonal in [10..41] (span=31):
	//    - With clip_factor=4.0x, CLAHE stretches span to >= 120 while limiting histogram peaks
	//    - With clip_factor=16.0x (unclipped), CLAHE stretches span to >= 240
	for y: u32 = 0; y < 128; y += 1 {
		for x: u32 = 0; x < 128; x += 1 {
			g_ctx.luma_in[y*128+x] = u8(10 + ((x + y) & 31))
		}
	}
	clahe_luma(&g_ctx, 128, 128, 4*256)
	min_v: u8 = 255
	max_v: u8 = 0
	for i: u32 = 0; i < 128*128; i += 1 {
		v := g_ctx.luma_out[i]
		if v < min_v { min_v = v }
		if v > max_v { max_v = v }
	}
	if (max_v - min_v) < 120 {
		return false
	}

	clahe_luma(&g_ctx, 128, 128, 16*256)
	min_v = 255
	max_v = 0
	for i: u32 = 0; i < 128*128; i += 1 {
		v := g_ctx.luma_out[i]
		if v < min_v { min_v = v }
		if v > max_v { max_v = v }
	}
	return (max_v - min_v) >= 240
}

synthesize_scene :: proc "contextless" (w, h, round: u32) {
	seed := u64(0x9E3779B97F4A7C15) ~ (u64(round) * 0xBF58476D1CE4E5B9)
	for y: u32 = 0; y < h; y += 1 {
		for x: u32 = 0; x < w; x += 1 {
			seed ~= seed << 13
			seed ~= seed >> 7
			seed ~= seed << 17

			idx := y*w + x
			off := idx * 3
			// Combine dark shadow quadrants, foggy midtones, and specular highlights
			quad := ((x / (w / 2)) * 2) + (y / (h / 2))
			noise := u32(seed & 15)
			r, g, b: u32
			if quad == 0 {
				// Underexposed shadow patch
				r = 12 + ((x * 23) / w) + noise
				g = 16 + ((y * 27) / h) + noise
				b = 20 + (((x ~ y) * 19) / w) + noise
			} else if quad == 1 {
				// Foggy midtone gradient
				r = 110 + ((x * 32) / w) + (noise >> 1)
				g = 118 + ((y * 30) / h) + (noise >> 1)
				b = 114 + ((x * 24) / w) + (noise >> 1)
			} else if quad == 2 {
				// High-key highlight patch
				r = 200 + ((x * 35) / w) + (noise >> 2)
				g = 210 + ((y * 28) / h) + (noise >> 2)
				b = 195 + (((x + y) * 18) / (w + h)) + (noise >> 2)
			} else {
				// Checkerboard texture with radial vignette
				dx := i32(x) - i32(w*3/4)
				dy := i32(y) - i32(h*3/4)
				d2 := u32(dx*dx + dy*dy)
				base := u32(40) + ((d2 * 140) / (w*w/4 + 1))
				if ((x/4 + y/4 + round) & 1) == 0 {
					base += 32
				}
				r = base + noise
				g = (base * 3) / 4 + noise
				b = (base * 5) / 4 + noise
			}
			if r > 255 { r = 255 }
			if g > 255 { g = 255 }
			if b > 255 { b = 255 }
			g_ctx.rgb_in[off] = u8(r)
			g_ctx.rgb_in[off+1] = u8(g)
			g_ctx.rgb_in[off+2] = u8(b)
		}
	}
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	if !verify_kat() {
		return 0xDEAD0001
	}

	widths := [4]u32{128, 160, 96, 160}
	heights := [4]u32{128, 120, 96, 128}
	clips := [4]u32{384, 640, 1024, 1536} // 1.5x, 2.5x, 4.0x, 6.0x in Q8

	checksum: u64 = 14695981039346656037
	for round: u32 = 0; round < 6; round += 1 {
		w := widths[round & 3]
		h := heights[round & 3]
		clip_q8 := clips[round & 3]
		synthesize_scene(w, h, round)
		clahe_rgb(&g_ctx, w, h, clip_q8)

		// Hash all 64 tile CDFs (strided) and RGB output pixels
		for t: u32 = 0; t < NUM_TILES; t += 1 {
			base := t * HIST_BINS
			for b: u32 = 0; b < HIST_BINS; b += 8 {
				checksum = fnv1a64_u8(checksum, g_ctx.cdfs[base+b])
			}
		}
		nbytes := w * h * 3
		for i: u32 = 0; i < nbytes; i += 3 {
			checksum = fnv1a64_u8(checksum, g_ctx.rgb_out[i])
			checksum = fnv1a64_u8(checksum, g_ctx.rgb_out[i+1])
			checksum = fnv1a64_u8(checksum, g_ctx.rgb_out[i+2])
		}
	}

	return checksum
}
