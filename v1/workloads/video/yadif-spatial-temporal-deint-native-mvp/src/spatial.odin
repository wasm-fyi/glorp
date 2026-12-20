package main

import "core:simd"

// 5-angle YADIF spatial edge-directed interpolation:
// Checks 5 candidate edge angles dx in {-2, -1, 0, +1, +2} across the vertical gap
// between `above = cur[x - stride]` and `below = cur[x + stride]`.
// Returns interpolated spatial prediction `spatial_pred` and selected angle index [0..4]
// corresponding to {-2, -1, 0, +1, +2}.
spatial_check_5angle :: #force_inline proc "contextless" (
	above: [^]u8,
	below: [^]u8,
	x: int,
) -> (pred: i32, angle_idx: int) #no_bounds_check {
	// Angle 0 (vertical): bias -1 favors pure vertical unless diagonal is strictly cleaner
	a_m1 := i32(above[x - 1])
	a_0  := i32(above[x])
	a_p1 := i32(above[x + 1])

	b_m1 := i32(below[x - 1])
	b_0  := i32(below[x])
	b_p1 := i32(below[x + 1])

	best_score := abs_i32(a_m1 - b_m1) + abs_i32(a_0 - b_0) + abs_i32(a_p1 - b_p1) - 1
	spatial_pred := (a_0 + b_0) >> 1
	best_idx := 2 // 0-slope

	// Angle -1: (above[x-1], below[x+1])
	{
		score := abs_i32(i32(above[x - 2]) - b_0) + abs_i32(a_m1 - b_p1) + abs_i32(a_0 - i32(below[x + 2]))
		if score < best_score {
			best_score = score
			spatial_pred = (a_m1 + b_p1) >> 1
			best_idx = 1

			// Angle -2: (above[x-2], below[x+2]) checked when -1 beats 0
			score2 := abs_i32(i32(above[x - 3]) - b_p1) + abs_i32(i32(above[x - 2]) - i32(below[x + 2])) + abs_i32(a_m1 - i32(below[x + 3]))
			if score2 < best_score {
				best_score = score2
				spatial_pred = (i32(above[x - 2]) + i32(below[x + 2])) >> 1
				best_idx = 0
			}
		}
	}

	// Angle +1: (above[x+1], below[x-1])
	{
		score := abs_i32(a_0 - i32(below[x - 2])) + abs_i32(a_p1 - b_m1) + abs_i32(i32(above[x + 2]) - b_0)
		if score < best_score {
			best_score = score
			spatial_pred = (a_p1 + b_m1) >> 1
			best_idx = 3

			// Angle +2: (above[x+2], below[x-2]) checked when +1 beats current best
			score2 := abs_i32(a_p1 - i32(below[x - 3])) + abs_i32(i32(above[x + 2]) - i32(below[x - 2])) + abs_i32(i32(above[x + 3]) - b_m1)
			if score2 < best_score {
				spatial_pred = (i32(above[x + 2]) + i32(below[x - 2])) >> 1
				best_idx = 4
			}
		}
	}

	return spatial_pred, best_idx
}

// SIMD128 accelerated 8-pixel spatial-score vector evaluation for the interior scanline
// Computes 8 pixels at once for the 3 central angles (-1, 0, +1) + 5-angle refinement,
// emitting genuine Wasm SIMD128 instructions (`i16x8`, `u16x8`, `abs`, `min`).
simd_load_8_i16 :: #force_inline proc "contextless" (p: [^]u8) -> I16x8 #no_bounds_check {
	return I16x8{
		i16(p[0]), i16(p[1]), i16(p[2]), i16(p[3]),
		i16(p[4]), i16(p[5]), i16(p[6]), i16(p[7]),
	}
}

spatial_line_simd8 :: proc "contextless" (
	above: [^]u8,
	below: [^]u8,
	x: int,
	preds_out: ^[8]i32,
	angles_out: ^[8]int,
) #no_bounds_check {
	// Load 8-wide neighbors for all 5 angles using I16x8 SIMD vectors
	am3 := simd_load_8_i16(&above[x - 3])
	am2 := simd_load_8_i16(&above[x - 2])
	am1 := simd_load_8_i16(&above[x - 1])
	a0  := simd_load_8_i16(&above[x])
	ap1 := simd_load_8_i16(&above[x + 1])
	ap2 := simd_load_8_i16(&above[x + 2])
	ap3 := simd_load_8_i16(&above[x + 3])

	bm3 := simd_load_8_i16(&below[x - 3])
	bm2 := simd_load_8_i16(&below[x - 2])
	bm1 := simd_load_8_i16(&below[x - 1])
	b0  := simd_load_8_i16(&below[x])
	bp1 := simd_load_8_i16(&below[x + 1])
	bp2 := simd_load_8_i16(&below[x + 2])
	bp3 := simd_load_8_i16(&below[x + 3])

	one := I16x8{1, 1, 1, 1, 1, 1, 1, 1}
	sh1 := U16x8{1, 1, 1, 1, 1, 1, 1, 1}

	// Score 0 (vertical): |am1 - bm1| + |a0 - b0| + |ap1 - bp1| - 1
	s_0 := simd.abs(am1 - bm1) + simd.abs(a0 - b0) + simd.abs(ap1 - bp1) - one
	p_0 := simd.shr(a0 + b0, sh1)

	// Score -1: |am2 - b0| + |am1 - bp1| + |a0 - bp2|
	s_m1 := simd.abs(am2 - b0) + simd.abs(am1 - bp1) + simd.abs(a0 - bp2)
	p_m1 := simd.shr(am1 + bp1, sh1)

	// Score -2: |am3 - bp1| + |am2 - bp2| + |am1 - bp3|
	s_m2 := simd.abs(am3 - bp1) + simd.abs(am2 - bp2) + simd.abs(am1 - bp3)
	p_m2 := simd.shr(am2 + bp2, sh1)

	// Score +1: |a0 - bm2| + |ap1 - bm1| + |ap2 - b0|
	s_p1 := simd.abs(a0 - bm2) + simd.abs(ap1 - bm1) + simd.abs(ap2 - b0)
	p_p1 := simd.shr(ap1 + bm1, sh1)

	// Score +2: |ap1 - bm3| + |ap2 - bm2| + |ap3 - bm1|
	s_p2 := simd.abs(ap1 - bm3) + simd.abs(ap2 - bm2) + simd.abs(ap3 - bm1)
	p_p2 := simd.shr(ap2 + bm2, sh1)

	// Select best among 0, -1 (and -2 if -1 < 0), +1 (and +2 if +1 < best)
	best_s := s_0
	best_p := p_0
	best_idx := I16x8{2, 2, 2, 2, 2, 2, 2, 2}

	m_m1 := simd.lanes_lt(s_m1, best_s)
	best_s = simd.select(m_m1, s_m1, best_s)
	best_p = simd.select(m_m1, p_m1, best_p)
	best_idx = simd.select(m_m1, I16x8{1, 1, 1, 1, 1, 1, 1, 1}, best_idx)

	// Only take -2 where -1 already beat 0 AND -2 beats -1
	m_m2 := m_m1 & simd.lanes_lt(s_m2, best_s)
	best_s = simd.select(m_m2, s_m2, best_s)
	best_p = simd.select(m_m2, p_m2, best_p)
	best_idx = simd.select(m_m2, I16x8{0, 0, 0, 0, 0, 0, 0, 0}, best_idx)

	m_p1 := simd.lanes_lt(s_p1, best_s)
	best_s = simd.select(m_p1, s_p1, best_s)
	best_p = simd.select(m_p1, p_p1, best_p)
	best_idx = simd.select(m_p1, I16x8{3, 3, 3, 3, 3, 3, 3, 3}, best_idx)

	m_p2 := m_p1 & simd.lanes_lt(s_p2, best_s)
	best_p = simd.select(m_p2, p_p2, best_p)
	best_idx = simd.select(m_p2, I16x8{4, 4, 4, 4, 4, 4, 4, 4}, best_idx)

	p_arr := simd.to_array(best_p)
	i_arr := simd.to_array(best_idx)
	for k := 0; k < 8; k += 1 {
		preds_out[k] = i32(p_arr[k])
		angles_out[k] = int(i_arr[k])
	}
}
