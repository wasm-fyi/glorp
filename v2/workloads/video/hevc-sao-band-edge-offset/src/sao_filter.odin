package main

import "core:simd"

U8x16 :: #simd[16]u8
I8x16 :: #simd[16]i8

load_u8x16 :: #force_inline proc "contextless" (ptr: rawptr) -> U8x16 {
	return (^U8x16)(ptr)^
}

store_u8x16 :: #force_inline proc "contextless" (ptr: rawptr, v: U8x16) {
	(^U8x16)(ptr)^ = v
}

// SIMD128 Band Offset reconstruction across a 64x64 CTU using a 32-band LUT
apply_sao_bo_ctu :: proc "contextless" (
	rec: []u8,
	out: []u8,
	x0, y0: int,
	params: SaoCtuParams,
) {
	pos_lut: [32]u8
	neg_lut: [32]u8
	for k := 0; k < 4; k += 1 {
		b := (int(params.band_pos) + k) & 31
		off := params.offsets[k]
		if off > 0 {
			pos_lut[b] = u8(off)
		} else if off < 0 {
			neg_lut[b] = u8(-off)
		}
	}

	for y := y0; y < y0 + CTU_SIZE; y += 1 {
		row := y * FRAME_W
		for x := x0; x < x0 + CTU_SIZE; x += 16 {
			idx := row + x
			vr := load_u8x16(&rec[idx])
			arr := simd.to_array(vr)

			pos_arr: [16]u8
			neg_arr: [16]u8
			for lane := 0; lane < 16; lane += 1 {
				b := arr[lane] >> 3
				pos_arr[lane] = pos_lut[b]
				neg_arr[lane] = neg_lut[b]
			}
			res := simd.saturating_add(vr, transmute(U8x16)pos_arr)
			res = simd.saturating_sub(res, transmute(U8x16)neg_arr)
			store_u8x16(&out[idx], res)
		}
	}
}

// Pure SIMD128 Edge Offset reconstruction using i8x16.swizzle + saturating add/sub
apply_sao_eo_ctu :: proc "contextless" (
	rec: []u8,
	out: []u8,
	x0, y0: int,
	params: SaoCtuParams,
) {
	dx, dy: int
	switch params.mode {
	case .EO_0:
		dx, dy = 1, 0
	case .EO_90:
		dx, dy = 0, 1
	case .EO_135:
		dx, dy = 1, 1
	case .EO_45:
		dx, dy = -1, 1
	case .OFF, .BO:
		return
	}
	step := dy * FRAME_W + dx

	// Split signed 5-entry edgeIdx offsets into unsigned pos/neg 16B swizzle tables
	eo_raw := [5]i8{
		params.offsets[0], // edgeIdx 0: valley (>= 0)
		params.offsets[1], // edgeIdx 1: concave (>= 0)
		0,                 // edgeIdx 2: flat
		params.offsets[2], // edgeIdx 3: convex (<= 0)
		params.offsets[3], // edgeIdx 4: peak (<= 0)
	}
	pos_tbl_arr: [16]u8
	neg_tbl_arr: [16]u8
	for k := 0; k < 5; k += 1 {
		if eo_raw[k] > 0 {
			pos_tbl_arr[k] = u8(eo_raw[k])
		} else if eo_raw[k] < 0 {
			neg_tbl_arr[k] = u8(-eo_raw[k])
		}
	}
	pos_tbl := transmute(U8x16)pos_tbl_arr
	neg_tbl := transmute(U8x16)neg_tbl_arr

	ONE_U8 :: U8x16{1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1}
	TWO_U8 :: U8x16{2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2}

	for y := y0; y < y0 + CTU_SIZE; y += 1 {
		if y == 0 || y == FRAME_H - 1 {
			continue
		}
		row := y * FRAME_W
		x_start := x0 == 0 ? 1 : x0
		x_end := (x0 + CTU_SIZE == FRAME_W) ? FRAME_W - 1 : x0 + CTU_SIZE

		x := x_start
		for ; x + 16 <= x_end; x += 16 {
			idx := row + x
			vc := load_u8x16(&rec[idx])
			va := load_u8x16(&rec[idx - step])
			vb := load_u8x16(&rec[idx + step])

			gt_a := simd.lanes_gt(vc, va) & ONE_U8
			lt_a := simd.lanes_lt(vc, va) & ONE_U8
			gt_b := simd.lanes_gt(vc, vb) & ONE_U8
			lt_b := simd.lanes_lt(vc, vb) & ONE_U8

			edge_idx := TWO_U8 + gt_a + gt_b - lt_a - lt_b
			pos_off := simd.runtime_swizzle(pos_tbl, edge_idx)
			neg_off := simd.runtime_swizzle(neg_tbl, edge_idx)
			res := simd.saturating_sub(simd.saturating_add(vc, pos_off), neg_off)
			store_u8x16(&out[idx], res)
		}

		for ; x < x_end; x += 1 {
			idx := row + x
			c := i32(rec[idx])
			e := 2 + sign_i32(c, i32(rec[idx - step])) + sign_i32(c, i32(rec[idx + step]))
			out[idx] = u8(clip_i32(c + i32(eo_raw[e]), 0, 255))
		}
	}
}

apply_ctu_sao :: proc "contextless" (
	rec: []u8,
	out: []u8,
	x0, y0: int,
	params: SaoCtuParams,
) {
	switch params.mode {
	case .OFF:
		return
	case .BO:
		apply_sao_bo_ctu(rec, out, x0, y0, params)
	case .EO_0, .EO_90, .EO_135, .EO_45:
		apply_sao_eo_ctu(rec, out, x0, y0, params)
	}
}
