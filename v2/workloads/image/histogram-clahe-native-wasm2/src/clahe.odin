package main

// Runs 8x8 tile-clipped histogram equalization with bilinear tile blending on ctx.luma_in -> ctx.luma_out.
clahe_luma :: proc "contextless" (ctx: ^ClaheContext, w, h: u32, clip_factor_q8: u32) {
	build_tile_weights(ctx, w, h)

	for i: u32 = 0; i < NUM_TILES*HIST_BINS; i += 1 {
		ctx.hist[i] = 0
	}

	tile_counts: [NUM_TILES]u32
	for t: u32 = 0; t < NUM_TILES; t += 1 {
		tile_counts[t] = 0
	}

	// Accumulate per-tile luminance histograms
	for y: u32 = 0; y < h; y += 1 {
		ty := (y * GRID_Y) / h
		row := y * w
		for x: u32 = 0; x < w; x += 1 {
			tx := (x * GRID_X) / w
			t := ty*GRID_X + tx
			v := u32(ctx.luma_in[row+x])
			ctx.hist[t*HIST_BINS+v] += 1
			tile_counts[t] += 1
		}
	}

	// Clip and build 64 x 256-bin CDF LUTs
	for t: u32 = 0; t < NUM_TILES; t += 1 {
		cnt := tile_counts[t]
		// clip_limit = max(1, (cnt * clip_factor_q8) / (256 * 256))
		clip_lim := (cnt * clip_factor_q8 + (HIST_BINS*128)) / (HIST_BINS * 256)
		if clip_lim < 1 { clip_lim = 1 }
		clip_and_normalize_tile(ctx, t, cnt, clip_lim)
	}

	// Bilinear blend across 4 surrounding tile CDFs
	for y: u32 = 0; y < h; y += 1 {
		ty0 := u32(ctx.tile_idx_y0[y]) * GRID_X
		ty1 := u32(ctx.tile_idx_y1[y]) * GRID_X
		wy0 := u32(ctx.tile_wy0[y])
		wy1 := u32(ctx.tile_wy1[y])
		row := y * w

		for x: u32 = 0; x < w; x += 1 {
			tx0 := u32(ctx.tile_idx_x0[x])
			tx1 := u32(ctx.tile_idx_x1[x])
			wx0 := u32(ctx.tile_wx0[x])
			wx1 := u32(ctx.tile_wx1[x])

			pix := u32(ctx.luma_in[row+x])
			c00 := u32(ctx.cdfs[(ty0+tx0)*HIST_BINS+pix])
			c10 := u32(ctx.cdfs[(ty0+tx1)*HIST_BINS+pix])
			c01 := u32(ctx.cdfs[(ty1+tx0)*HIST_BINS+pix])
			c11 := u32(ctx.cdfs[(ty1+tx1)*HIST_BINS+pix])

			top := c00*wx0 + c10*wx1
			bot := c01*wx0 + c11*wx1
			blended := (top*wy0 + bot*wy1 + 32768) >> 16
			if blended > 255 { blended = 255 }
			ctx.luma_out[row+x] = u8(blended)
		}
	}
}

// Applies CLAHE in luminance space and rescales RGB channels proportionally to preserve hue.
clahe_rgb :: proc "contextless" (ctx: ^ClaheContext, w, h: u32, clip_factor_q8: u32) {
	n := w * h
	for i: u32 = 0; i < n; i += 1 {
		off := i * 3
		r := u32(ctx.rgb_in[off])
		g := u32(ctx.rgb_in[off+1])
		b := u32(ctx.rgb_in[off+2])
		y := (77*r + 150*g + 29*b + 128) >> 8
		if y > 255 { y = 255 }
		ctx.luma_in[i] = u8(y)
	}

	clahe_luma(ctx, w, h, clip_factor_q8)

	for i: u32 = 0; i < n; i += 1 {
		off := i * 3
		yin := u32(ctx.luma_in[i]) + 1
		yout := u32(ctx.luma_out[i]) + 1
		for c: u32 = 0; c < 3; c += 1 {
			v := (u32(ctx.rgb_in[off+c])*yout + yin/2) / yin
			if v > 255 { v = 255 }
			ctx.rgb_out[off+c] = u8(v)
		}
	}
}
