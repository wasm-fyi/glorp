package main

GRID_X :: 8
GRID_Y :: 8
NUM_TILES :: GRID_X * GRID_Y
HIST_BINS :: 256
MAX_IMG_W :: 160
MAX_IMG_H :: 128
MAX_PIXELS :: MAX_IMG_W * MAX_IMG_H

ClaheContext :: struct {
	hist:        [NUM_TILES * HIST_BINS]u32,
	cdfs:        [NUM_TILES * HIST_BINS]u8,
	tile_idx_x0: [MAX_IMG_W]u8,
	tile_idx_x1: [MAX_IMG_W]u8,
	tile_wx0:    [MAX_IMG_W]u16,
	tile_wx1:    [MAX_IMG_W]u16,
	tile_idx_y0: [MAX_IMG_H]u8,
	tile_idx_y1: [MAX_IMG_H]u8,
	tile_wy0:    [MAX_IMG_H]u16,
	tile_wy1:    [MAX_IMG_H]u16,
	luma_in:     [MAX_PIXELS]u8,
	luma_out:    [MAX_PIXELS]u8,
	rgb_in:      [MAX_PIXELS * 3]u8,
	rgb_out:     [MAX_PIXELS * 3]u8,
}

// Precomputes 1D Q8 bilinear weights and surrounding tile indices along X and Y.
build_tile_weights :: proc "contextless" (ctx: ^ClaheContext, w, h: u32) {
	// Work in 2x fixed-point coordinates so half-tile centers are exact integers:
	// pixel x center = 2*x + 1; tile tx center = (2*tx + 1) * w / GRID_X
	for x: u32 = 0; x < w; x += 1 {
		px2 := i32(x)*2*GRID_X + GRID_X
		first_c := i32(w)
		last_c := i32((2*GRID_X - 1) * w)
		if px2 <= first_c {
			ctx.tile_idx_x0[x] = 0
			ctx.tile_idx_x1[x] = 0
			ctx.tile_wx0[x] = 256
			ctx.tile_wx1[x] = 0
		} else if px2 >= last_c {
			ctx.tile_idx_x0[x] = u8(GRID_X - 1)
			ctx.tile_idx_x1[x] = u8(GRID_X - 1)
			ctx.tile_wx0[x] = 256
			ctx.tile_wx1[x] = 0
		} else {
			rel := px2 - first_c
			span := i32(2 * w)
			tx0 := u32(rel / span)
			if tx0 >= GRID_X - 1 {
				tx0 = GRID_X - 2
			}
			rem := rel - i32(tx0)*span
			w1 := u16((rem*256 + span/2) / span)
			if w1 > 256 { w1 = 256 }
			ctx.tile_idx_x0[x] = u8(tx0)
			ctx.tile_idx_x1[x] = u8(tx0 + 1)
			ctx.tile_wx1[x] = w1
			ctx.tile_wx0[x] = 256 - w1
		}
	}

	for y: u32 = 0; y < h; y += 1 {
		py2 := i32(y)*2*GRID_Y + GRID_Y
		first_c := i32(h)
		last_c := i32((2*GRID_Y - 1) * h)
		if py2 <= first_c {
			ctx.tile_idx_y0[y] = 0
			ctx.tile_idx_y1[y] = 0
			ctx.tile_wy0[y] = 256
			ctx.tile_wy1[y] = 0
		} else if py2 >= last_c {
			ctx.tile_idx_y0[y] = u8(GRID_Y - 1)
			ctx.tile_idx_y1[y] = u8(GRID_Y - 1)
			ctx.tile_wy0[y] = 256
			ctx.tile_wy1[y] = 0
		} else {
			rel := py2 - first_c
			span := i32(2 * h)
			ty0 := u32(rel / span)
			if ty0 >= GRID_Y - 1 {
				ty0 = GRID_Y - 2
			}
			rem := rel - i32(ty0)*span
			w1 := u16((rem*256 + span/2) / span)
			if w1 > 256 { w1 = 256 }
			ctx.tile_idx_y0[y] = u8(ty0)
			ctx.tile_idx_y1[y] = u8(ty0 + 1)
			ctx.tile_wy1[y] = w1
			ctx.tile_wy0[y] = 256 - w1
		}
	}
}

// Clips a tile's 256-bin histogram, redistributes excess uniformly, and computes its normalized CDF LUT.
clip_and_normalize_tile :: proc "contextless" (ctx: ^ClaheContext, tile_idx: u32, tile_pixels: u32, clip_limit: u32) {
	base := tile_idx * HIST_BINS
	if tile_pixels == 0 {
		for b: u32 = 0; b < HIST_BINS; b += 1 {
			ctx.cdfs[base+b] = u8(b)
		}
		return
	}

	eff_clip := clip_limit
	if eff_clip < 1 { eff_clip = 1 }

	excess: u32 = 0
	for b: u32 = 0; b < HIST_BINS; b += 1 {
		v := ctx.hist[base+b]
		if v > eff_clip {
			excess += v - eff_clip
			ctx.hist[base+b] = eff_clip
		}
	}

	// Uniform redistribution + even strided remainder pass (Zuiderveld 1994)
	if excess > 0 {
		avg_inc := excess / HIST_BINS
		rem := excess % HIST_BINS
		if avg_inc > 0 {
			for b: u32 = 0; b < HIST_BINS; b += 1 {
				ctx.hist[base+b] += avg_inc
			}
		}
		if rem > 0 {
			step := HIST_BINS / rem
			if step < 1 { step = 1 }
			pos: u32 = 0
			for rem > 0 {
				ctx.hist[base+pos] += 1
				rem -= 1
				pos = (pos + step) & (HIST_BINS - 1)
			}
		}
	}

	// Build cumulative distribution and normalize to [0..255]
	running: u32 = 0
	cdf_min: u32 = 0
	found_min := false
	denom := tile_pixels
	for b: u32 = 0; b < HIST_BINS; b += 1 {
		running += ctx.hist[base+b]
		if !found_min && running > 0 {
			cdf_min = running
			found_min = true
		}
		if running <= cdf_min {
			ctx.cdfs[base+b] = 0
		} else if denom <= cdf_min {
			ctx.cdfs[base+b] = 255
		} else {
			num := (running - cdf_min) * 255
			den := denom - cdf_min
			val := (num + den/2) / den
			if val > 255 { val = 255 }
			ctx.cdfs[base+b] = u8(val)
		}
	}
}
