package main

import "core:simd"

// Full YADIF spatial-temporal deinterlacing filter line for a missing scanline `y`
// using previous field/frame (`prev`), current (`cur`), and next (`next`).
// `prev2` and `next2` point to the two adjacent fields (determined by field parity).
yadif_filter_line :: proc "contextless" (
	dst: [^]u8,
	prev: [^]u8,
	cur: [^]u8,
	next: [^]u8,
	stride: int,
	w: int,
	mode: YadifMode,
	stats: ^DeintStats,
) #no_bounds_check {
	mrefs := -stride
	prefs := stride
	mrefs2 := -2 * stride
	prefs2 := 2 * stride

	// Left edge (x = 0..2): clamp without out-of-bounds spatial offsets
	for x := 0; x < 3 && x < w; x += 1 {
		c := i32(cur[mrefs + x])
		d := (i32(prev[x]) + i32(next[x])) >> 1
		e := i32(cur[prefs + x])
		spatial_pred := (c + e) >> 1
		t_diff0 := abs_i32(i32(prev[x]) - i32(next[x]))
		t_diff1 := (abs_i32(i32(prev[mrefs + x]) - c) + abs_i32(i32(prev[prefs + x]) - e)) >> 1
		t_diff2 := (abs_i32(i32(next[mrefs + x]) - c) + abs_i32(i32(next[prefs + x]) - e)) >> 1
		diff := max_i32(t_diff0 >> 1, max_i32(t_diff1, t_diff2))

		if mode != .FrameNoSpatial {
			b := (i32(prev[mrefs2 + x]) + i32(next[mrefs2 + x])) >> 1
			f := (i32(prev[prefs2 + x]) + i32(next[prefs2 + x])) >> 1
			tmax := max_i32(max_i32(d - e, d - c), min_i32(b - d, f - d))
			tmin := min_i32(min_i32(d - e, d - c), max_i32(b - d, f - d))
			diff = max_i32(diff, max_i32(tmin, -tmax))
		}
		if spatial_pred > d + diff {
			spatial_pred = d + diff
			stats.temporal_clamps += 1
		} else if spatial_pred < d - diff {
			spatial_pred = d - diff
			stats.temporal_clamps += 1
		}
		dst[x] = clamp_u8(spatial_pred)
		stats.angle_counts[2] += 1
	}

	// Interior [3 .. w - 3): SIMD128 8-wide spatial + temporal bounds
	x := 3
	above: [^]u8 = &cur[mrefs]
	below: [^]u8 = &cur[prefs]
	sh1 := U16x8{1, 1, 1, 1, 1, 1, 1, 1}
	for ; x + 8 <= w - 3; x += 8 {
		sp_preds: [8]i32
		sp_angles: [8]int
		spatial_line_simd8(above, below, x, &sp_preds, &sp_angles)

		// SIMD128 temporal difference & bounds check across 8 lanes
		c_v := simd_load_8_i16(&cur[mrefs + x])
		e_v := simd_load_8_i16(&cur[prefs + x])
		p0_v := simd_load_8_i16(&prev[x])
		n0_v := simd_load_8_i16(&next[x])
		pm_v := simd_load_8_i16(&prev[mrefs + x])
		pp_v := simd_load_8_i16(&prev[prefs + x])
		nm_v := simd_load_8_i16(&next[mrefs + x])
		np_v := simd_load_8_i16(&next[prefs + x])

		d_v := simd.shr(p0_v + n0_v, sh1)
		td0 := simd.shr(simd.abs(p0_v - n0_v), sh1)
		td1 := simd.shr(simd.abs(pm_v - c_v) + simd.abs(pp_v - e_v), sh1)
		td2 := simd.shr(simd.abs(nm_v - c_v) + simd.abs(np_v - e_v), sh1)
		diff_v := simd.max(td0, simd.max(td1, td2))

		if mode != .FrameNoSpatial {
			pm2_v := simd_load_8_i16(&prev[mrefs2 + x])
			nm2_v := simd_load_8_i16(&next[mrefs2 + x])
			pp2_v := simd_load_8_i16(&prev[prefs2 + x])
			np2_v := simd_load_8_i16(&next[prefs2 + x])
			b_v := simd.shr(pm2_v + nm2_v, sh1)
			f_v := simd.shr(pp2_v + np2_v, sh1)
			de := d_v - e_v
			dc := d_v - c_v
			bd := b_v - d_v
			fd := f_v - d_v
			tmax_v := simd.max(simd.max(de, dc), simd.min(bd, fd))
			tmin_v := simd.min(simd.min(de, dc), simd.max(bd, fd))
			diff_v = simd.max(diff_v, simd.max(tmin_v, -tmax_v))
		}

		d_arr := simd.to_array(d_v)
		diff_arr := simd.to_array(diff_v)
		for k := 0; k < 8; k += 1 {
			d := i32(d_arr[k])
			diff := i32(diff_arr[k])
			sp := sp_preds[k]
			if sp > d + diff {
				sp = d + diff
				stats.temporal_clamps += 1
			} else if sp < d - diff {
				sp = d - diff
				stats.temporal_clamps += 1
			}
			dst[x + k] = clamp_u8(sp)
			stats.angle_counts[sp_angles[k]] += 1
		}
	}

	// Right tail [x .. w)
	for ; x < w; x += 1 {
		c := i32(cur[mrefs + x])
		d := (i32(prev[x]) + i32(next[x])) >> 1
		e := i32(cur[prefs + x])
		spatial_pred := (c + e) >> 1
		angle_idx := 2
		if x >= 3 && x + 3 < w {
			spatial_pred, angle_idx = spatial_check_5angle(above, below, x)
		}

		t_diff0 := abs_i32(i32(prev[x]) - i32(next[x]))
		t_diff1 := (abs_i32(i32(prev[mrefs + x]) - c) + abs_i32(i32(prev[prefs + x]) - e)) >> 1
		t_diff2 := (abs_i32(i32(next[mrefs + x]) - c) + abs_i32(i32(next[prefs + x]) - e)) >> 1
		diff := max_i32(t_diff0 >> 1, max_i32(t_diff1, t_diff2))

		if mode != .FrameNoSpatial {
			b := (i32(prev[mrefs2 + x]) + i32(next[mrefs2 + x])) >> 1
			f := (i32(prev[prefs2 + x]) + i32(next[prefs2 + x])) >> 1
			tmax := max_i32(max_i32(d - e, d - c), min_i32(b - d, f - d))
			tmin := min_i32(min_i32(d - e, d - c), max_i32(b - d, f - d))
			diff = max_i32(diff, max_i32(tmin, -tmax))
		}
		if spatial_pred > d + diff {
			spatial_pred = d + diff
			stats.temporal_clamps += 1
		} else if spatial_pred < d - diff {
			spatial_pred = d - diff
			stats.temporal_clamps += 1
		}
		dst[x] = clamp_u8(spatial_pred)
		stats.angle_counts[angle_idx] += 1
	}
}

// Deinterlace an entire planar byte buffer (Y, U, or V) from (prev_f, cur_f, next_f)
yadif_filter_plane :: proc "contextless" (
	dst: [^]u8,
	prev_f: [^]u8,
	cur_f: [^]u8,
	next_f: [^]u8,
	w: int,
	h: int,
	parity: FieldParity,
	mode: YadifMode,
	stats: ^DeintStats,
) #no_bounds_check {
	for y := 0; y < h; y += 1 {
		row := y * w
		if (y & 1) == int(parity) {
			// Kept field scanline: direct copy from cur_f
			for x := 0; x < w; x += 1 {
				dst[row + x] = cur_f[row + x]
			}
		} else if y < 2 || y >= h - 2 {
			// Boundary missing scanline: vertical clamp interpolation
			y_above := y > 0 ? y - 1 : 0
			y_below := y + 1 < h ? y + 1 : h - 1
			for x := 0; x < w; x += 1 {
				dst[row + x] = u8((i32(cur_f[y_above * w + x]) + i32(cur_f[y_below * w + x])) >> 1)
			}
		} else {
			// Interior missing scanline: full YADIF spatial-temporal filter
			// When parity == Top (0), missing lines are odd (1, 3, ...):
			// prev/next adjacent fields are prev_f (if top field of cur) or cur_f/next_f.
			p_ptr: [^]u8 = (parity == .Top) ? &prev_f[row] : &cur_f[row]
			n_ptr: [^]u8 = (parity == .Top) ? &cur_f[row] : &next_f[row]
			yadif_filter_line(&dst[row], p_ptr, &cur_f[row], n_ptr, w, w, mode, stats)
		}
	}
}
