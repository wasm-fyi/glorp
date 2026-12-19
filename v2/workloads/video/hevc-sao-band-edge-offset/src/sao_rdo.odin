package main

// Collect 32-band BO histogram and 4-direction EO statistics for one 64x64 CTU
collect_ctu_sao_stats :: proc "contextless" (
	orig: []u8,
	rec: []u8,
	x0, y0: int,
	stats: ^SaoStats,
) {
	// Clear stats
	for b := 0; b < SAO_BANDS; b += 1 {
		stats.bo_count[b] = 0
		stats.bo_diff[b] = 0
	}
	for d := 0; d < 4; d += 1 {
		for k := 0; k < 5; k += 1 {
			stats.eo_count[d][k] = 0
			stats.eo_diff[d][k] = 0
		}
	}

	x1 := x0 + CTU_SIZE
	y1 := y0 + CTU_SIZE

	for y := y0; y < y1; y += 1 {
		row := y * FRAME_W
		for x := x0; x < x1; x += 1 {
			idx := row + x
			r := i32(rec[idx])
			diff := i32(orig[idx]) - r

			// 32-band BO histogram (upper 5 bits of 8-bit sample)
			band := r >> 3
			stats.bo_count[band] += 1
			stats.bo_diff[band] += diff

			// Skip frame boundary pixels for EO neighbors
			if x == 0 || x == FRAME_W - 1 || y == 0 || y == FRAME_H - 1 {
				continue
			}

			// EO_0: horizontal (-1,0) and (+1,0)
			e0 := 2 + sign_i32(r, i32(rec[idx - 1])) + sign_i32(r, i32(rec[idx + 1]))
			stats.eo_count[0][e0] += 1
			stats.eo_diff[0][e0] += diff

			// EO_90: vertical (0,-1) and (0,+1)
			e1 := 2 + sign_i32(r, i32(rec[idx - FRAME_W])) + sign_i32(r, i32(rec[idx + FRAME_W]))
			stats.eo_count[1][e1] += 1
			stats.eo_diff[1][e1] += diff

			// EO_135: main diagonal (-1,-1) and (+1,+1)
			e2 := 2 + sign_i32(r, i32(rec[idx - FRAME_W - 1])) + sign_i32(r, i32(rec[idx + FRAME_W + 1]))
			stats.eo_count[2][e2] += 1
			stats.eo_diff[2][e2] += diff

			// EO_45: anti-diagonal (+1,-1) and (-1,+1)
			e3 := 2 + sign_i32(r, i32(rec[idx - FRAME_W + 1])) + sign_i32(r, i32(rec[idx + FRAME_W - 1]))
			stats.eo_count[3][e3] += 1
			stats.eo_diff[3][e3] += diff
		}
	}
}

// Compute optimal quantized SAO offset minimizing (cnt * o^2 - 2 * o * diff) + lambda * |o|
best_offset_for_class :: proc "contextless" (cnt, diff, lo, hi, lambda_q: i32) -> (i8, i64) {
	if cnt <= 0 {
		return 0, 0
	}
	// Exact integer search over allowed range [-7..7] (guaranteed optimal and fast)
	best_o: i32 = 0
	best_cost: i64 = 0 // cost relative to offset=0
	for o := lo; o <= hi; o += 1 {
		if o == 0 {
			continue
		}
		abs_o := o < 0 ? -o : o
		delta_d := i64(cnt) * i64(o * o) - 2 * i64(o) * i64(diff)
		rate := i64(abs_o + 2) * i64(lambda_q)
		cost := delta_d + rate
		if cost < best_cost {
			best_cost = cost
			best_o = o
		}
	}
	return i8(best_o), best_cost
}

select_best_ctu_sao :: proc "contextless" (
	orig: []u8,
	rec: []u8,
	x0, y0: int,
	lambda_q: i32,
	stats: ^SaoStats,
) -> SaoCtuParams {
	collect_ctu_sao_stats(orig, rec, x0, y0, stats)

	best := SaoCtuParams{
		mode = .OFF,
		band_pos = 0,
		offsets = {0, 0, 0, 0},
		rd_gain = 0,
	}
	best_cost: i64 = 0

	// 1. Evaluate Band Offset across all 32 starting band positions
	bo_best_off: [SAO_BANDS]i8
	bo_best_cost: [SAO_BANDS]i64
	for b := 0; b < SAO_BANDS; b += 1 {
		o, c := best_offset_for_class(stats.bo_count[b], stats.bo_diff[b], -SAO_MAX_OFFSET, SAO_MAX_OFFSET, lambda_q)
		bo_best_off[b] = o
		bo_best_cost[b] = c
	}

	for s := 0; s < SAO_BANDS; s += 1 {
		total_cost: i64 = i64(lambda_q) * 6 // band_pos syntax overhead
		for k := 0; k < 4; k += 1 {
			total_cost += bo_best_cost[(s + k) & 31]
		}
		if total_cost < best_cost {
			best_cost = total_cost
			best.mode = .BO
			best.band_pos = u8(s)
			for k := 0; k < 4; k += 1 {
				best.offsets[k] = bo_best_off[(s + k) & 31]
			}
			best.rd_gain = -total_cost
		}
	}

	// 2. Evaluate 4 Edge Offset directions (HEVC sign-constrained 4-class offsets)
	eo_modes := [4]SaoType{.EO_0, .EO_90, .EO_135, .EO_45}
	for d := 0; d < 4; d += 1 {
		// Category mapping:
		// edgeIdx 0 (local valley)  -> class 0, offset in [0..7]
		// edgeIdx 1 (concave)       -> class 1, offset in [0..7]
		// edgeIdx 2 (flat)          -> offset = 0
		// edgeIdx 3 (convex)        -> class 2, offset in [-7..0]
		// edgeIdx 4 (local peak)    -> class 3, offset in [-7..0]
		o0, c0 := best_offset_for_class(stats.eo_count[d][0], stats.eo_diff[d][0], 0, SAO_MAX_OFFSET, lambda_q)
		o1, c1 := best_offset_for_class(stats.eo_count[d][1], stats.eo_diff[d][1], 0, SAO_MAX_OFFSET, lambda_q)
		o2, c2 := best_offset_for_class(stats.eo_count[d][3], stats.eo_diff[d][3], -SAO_MAX_OFFSET, 0, lambda_q)
		o3, c3 := best_offset_for_class(stats.eo_count[d][4], stats.eo_diff[d][4], -SAO_MAX_OFFSET, 0, lambda_q)

		total_cost := c0 + c1 + c2 + c3 + i64(lambda_q) * 4
		if total_cost < best_cost {
			best_cost = total_cost
			best.mode = eo_modes[d]
			best.band_pos = 0
			best.offsets = {o0, o1, o2, o3}
			best.rd_gain = -total_cost
		}
	}

	return best
}
