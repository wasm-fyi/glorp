package main

FRAME_W :: 96
FRAME_H :: 72
FRAME_PIXELS :: FRAME_W * FRAME_H
FRAME_RGB_BYTES :: FRAME_PIXELS * 3

DitherBuffers :: struct {
	err_curr:     [FRAME_W + 2][3]i32,
	err_next:     [FRAME_W + 2][3]i32,
	prev_rgb:     [FRAME_RGB_BYTES]u8,
	prev_indices: [FRAME_PIXELS]u8,
	has_prev:     bool,
}

clamp_i32 :: proc "contextless" (v, lo, hi: i32) -> i32 {
	if v < lo do return lo
	if v > hi do return hi
	return v
}

quantize_nearest_only :: proc "contextless" (
	rgb: ^[FRAME_RGB_BYTES]u8,
	pal: ^Palette256,
	out_idx: ^[FRAME_PIXELS]u8,
	w, h: int,
) -> u64 {
	total_sq_err: u64 = 0
	for y := 0; y < h; y += 1 {
		for x := 0; x < w; x += 1 {
			p := (y * w + x) * 3
			r := i32(rgb[p + 0])
			g := i32(rgb[p + 1])
			b := i32(rgb[p + 2])
			idx := palette_nearest_color(pal, r, g, b)
			out_idx[y * w + x] = idx
			dr := r - i32(pal.colors[idx][0])
			dg := g - i32(pal.colors[idx][1])
			db := b - i32(pal.colors[idx][2])
			total_sq_err += u64(dr * dr + dg * dg + db * db)
		}
	}
	return total_sq_err
}

// Serpentine Floyd-Steinberg error diffusion with dual-row Q4 fixed-point accumulator
// and temporal hysteresis damping for static pixels across video frames.
dither_floyd_steinberg_temporal :: proc "contextless" (
	bufs: ^DitherBuffers,
	rgb: ^[FRAME_RGB_BYTES]u8,
	pal: ^Palette256,
	out_idx: ^[FRAME_PIXELS]u8,
	w, h: int,
) -> (sq_err: u64, temporal_reused: u32) {
	for i := 0; i < w + 2; i += 1 {
		bufs.err_curr[i] = {0, 0, 0}
		bufs.err_next[i] = {0, 0, 0}
	}

	sq_err = 0
	temporal_reused = 0

	for y := 0; y < h; y += 1 {
		serpentine := (y & 1) == 1
		x_start := serpentine ? (w - 1) : 0
		x_end := serpentine ? -1 : w
		dir := serpentine ? -1 : 1

		for x := x_start; x != x_end; x += dir {
			px_idx := y * w + x
			p := px_idx * 3
			orig_r := i32(rgb[p + 0])
			orig_g := i32(rgb[p + 1])
			orig_b := i32(rgb[p + 2])

			// Temporal stability check: if pixel changed <= 2 levels from prev frame and prev index is close
			reused := false
			if bufs.has_prev {
				pr := i32(bufs.prev_rgb[p + 0])
				pg := i32(bufs.prev_rgb[p + 1])
				pb := i32(bufs.prev_rgb[p + 2])
				dr_t := orig_r - pr; if dr_t < 0 do dr_t = -dr_t
				dg_t := orig_g - pg; if dg_t < 0 do dg_t = -dg_t
				db_t := orig_b - pb; if db_t < 0 do db_t = -db_t
				if dr_t <= 2 && dg_t <= 2 && db_t <= 2 {
					prev_i := bufs.prev_indices[px_idx]
					if int(prev_i) < int(pal.count) {
						pr_q := i32(pal.colors[prev_i][0])
						pg_q := i32(pal.colors[prev_i][1])
						pb_q := i32(pal.colors[prev_i][2])
						ed := (orig_r - pr_q) * (orig_r - pr_q) +
						      (orig_g - pg_q) * (orig_g - pg_q) +
						      (orig_b - pb_q) * (orig_b - pb_q)
						if ed <= 384 {
							out_idx[px_idx] = prev_i
							reused = true
							temporal_reused += 1
						}
					}
				}
			}

			ex := x + 1
			// Clamp accumulated error to prevent runaway contrast bleeding
			acc_r := clamp_i32((bufs.err_curr[ex][0] + 8) >> 4, -64, 64)
			acc_g := clamp_i32((bufs.err_curr[ex][1] + 8) >> 4, -64, 64)
			acc_b := clamp_i32((bufs.err_curr[ex][2] + 8) >> 4, -64, 64)

			target_r := clamp_i32(orig_r + acc_r, 0, 255)
			target_g := clamp_i32(orig_g + acc_g, 0, 255)
			target_b := clamp_i32(orig_b + acc_b, 0, 255)

			chosen: u8 = 0
			if reused {
				chosen = out_idx[px_idx]
			} else {
				chosen = palette_nearest_color(pal, target_r, target_g, target_b)
				out_idx[px_idx] = chosen
			}

			qr := i32(pal.colors[chosen][0])
			qg := i32(pal.colors[chosen][1])
			qb := i32(pal.colors[chosen][2])

			// Measure quantization distortion against original pixel
			mr := orig_r - qr
			mg := orig_g - qg
			mb := orig_b - qb
			sq_err += u64(mr * mr + mg * mg + mb * mb)

			// Error to diffuse (dampened to 75% on temporally reused static pixels)
			er := target_r - qr
			eg := target_g - qg
			eb := target_b - qb
			if reused {
				er = (er * 3) >> 2
				eg = (eg * 3) >> 2
				eb = (eb * 3) >> 2
			}

			// Floyd-Steinberg weights: right=7/16, down-left=3/16, down=5/16, down-right=1/16
			bufs.err_curr[ex + dir][0] += er * 7
			bufs.err_curr[ex + dir][1] += eg * 7
			bufs.err_curr[ex + dir][2] += eb * 7

			bufs.err_next[ex - dir][0] += er * 3
			bufs.err_next[ex - dir][1] += eg * 3
			bufs.err_next[ex - dir][2] += eb * 3

			bufs.err_next[ex][0] += er * 5
			bufs.err_next[ex][1] += eg * 5
			bufs.err_next[ex][2] += eb * 5

			bufs.err_next[ex + dir][0] += er
			bufs.err_next[ex + dir][1] += eg
			bufs.err_next[ex + dir][2] += eb
		}

		// Swap dual-row accumulators
		for i := 0; i < w + 2; i += 1 {
			bufs.err_curr[i] = bufs.err_next[i]
			bufs.err_next[i] = {0, 0, 0}
		}
	}

	// Snapshot current frame for next temporal step
	for i := 0; i < w * h * 3; i += 1 {
		bufs.prev_rgb[i] = rgb[i]
	}
	for i := 0; i < w * h; i += 1 {
		bufs.prev_indices[i] = out_idx[i]
	}
	bufs.has_prev = true
	return sq_err, temporal_reused
}
