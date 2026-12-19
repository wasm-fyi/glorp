package main

import "core:simd"

F32x4 :: #simd[4]f32

PyramidLevelInfo :: struct {
	offset: int,
	width:  int,
	height: int,
}

// Total pixels across all 6 pyramid levels of 192x128:
// 192*128 + 96*64 + 48*32 + 24*16 + 12*8 + 6*4 = 24576 + 6144 + 1536 + 384 + 96 + 24 = 32760
PYR_TOTAL_PIXELS :: 32760

Pyramid :: struct {
	levels: [PYR_LEVELS]PyramidLevelInfo,
	data:   [PYR_TOTAL_PIXELS]F32x4,
}

g_temp_horiz: [W0 * H0]F32x4

pyramid_init_layout :: proc "contextless" (p: ^Pyramid) {
	off := 0
	w := W0
	h := H0
	for lvl := 0; lvl < PYR_LEVELS; lvl += 1 {
		p.levels[lvl] = PyramidLevelInfo{
			offset = off,
			width  = w,
			height = h,
		}
		off += w * h
		w >>= 1
		h >>= 1
	}
}

clamp_coord :: #force_inline proc "contextless" (x, limit: int) -> int {
	if x < 0 { return 0 }
	if x >= limit { return limit - 1 }
	return x
}

// 5-tap Burt-Adelson Gaussian downsample (weights [1, 4, 6, 4, 1] / 16)
gaussian_downsample_2x :: proc "contextless" (
	src: []F32x4, sw, sh: int,
	dst: []F32x4, dw, dh: int,
) {
	W0_TAP :: F32x4{0.0625, 0.0625, 0.0625, 0.0625}
	W1_TAP :: F32x4{0.25, 0.25, 0.25, 0.25}
	W2_TAP :: F32x4{0.375, 0.375, 0.375, 0.375}

	// Horizontal pass at full height, half width -> g_temp_horiz[y*dw + dx]
	for y := 0; y < sh; y += 1 {
		row_off := y * sw
		dst_row := y * dw
		for dx := 0; dx < dw; dx += 1 {
			sx := dx * 2
			p_m2 := src[row_off + clamp_coord(sx - 2, sw)]
			p_m1 := src[row_off + clamp_coord(sx - 1, sw)]
			p_0  := src[row_off + clamp_coord(sx,     sw)]
			p_p1 := src[row_off + clamp_coord(sx + 1, sw)]
			p_p2 := src[row_off + clamp_coord(sx + 2, sw)]
			acc := (p_m2 + p_p2) * W0_TAP + (p_m1 + p_p1) * W1_TAP + p_0 * W2_TAP
			g_temp_horiz[dst_row + dx] = acc
		}
	}

	// Vertical pass -> dst[dy*dw + dx]
	for dy := 0; dy < dh; dy += 1 {
		sy := dy * 2
		r_m2 := clamp_coord(sy - 2, sh) * dw
		r_m1 := clamp_coord(sy - 1, sh) * dw
		r_0  := clamp_coord(sy,     sh) * dw
		r_p1 := clamp_coord(sy + 1, sh) * dw
		r_p2 := clamp_coord(sy + 2, sh) * dw
		out_row := dy * dw
		for dx := 0; dx < dw; dx += 1 {
			p_m2 := g_temp_horiz[r_m2 + dx]
			p_m1 := g_temp_horiz[r_m1 + dx]
			p_0  := g_temp_horiz[r_0  + dx]
			p_p1 := g_temp_horiz[r_p1 + dx]
			p_p2 := g_temp_horiz[r_p2 + dx]
			dst[out_row + dx] = (p_m2 + p_p2) * W0_TAP + (p_m1 + p_p1) * W1_TAP + p_0 * W2_TAP
		}
	}
}

// 5-tap Burt-Adelson Gaussian upsample (2x zero-insert + 4x scaled separable filter)
// Even output samples (2*k) receive [1, 6, 1]/8 = [0.125, 0.75, 0.125]
// Odd  output samples (2*k+1) receive [4, 4]/8   = [0.5, 0.5]
gaussian_upsample_2x :: proc "contextless" (
	src: []F32x4, sw, sh: int,
	dst: []F32x4, dw, dh: int,
) {
	E_SIDE :: F32x4{0.125, 0.125, 0.125, 0.125}
	E_MID  :: F32x4{0.75, 0.75, 0.75, 0.75}
	O_HALF :: F32x4{0.5, 0.5, 0.5, 0.5}

	// Horizontal pass: sw x sh -> dw x sh in g_temp_horiz
	for y := 0; y < sh; y += 1 {
		srow := y * sw
		trow := y * dw
		for sx := 0; sx < sw; sx += 1 {
			xm1 := src[srow + clamp_coord(sx - 1, sw)]
			x0  := src[srow + sx]
			xp1 := src[srow + clamp_coord(sx + 1, sw)]
			dx := sx * 2
			g_temp_horiz[trow + dx] = (xm1 + xp1) * E_SIDE + x0 * E_MID
			if dx + 1 < dw {
				g_temp_horiz[trow + dx + 1] = (x0 + xp1) * O_HALF
			}
		}
	}

	// Vertical pass: dw x sh -> dw x dh in dst
	for sy := 0; sy < sh; sy += 1 {
		rm1 := clamp_coord(sy - 1, sh) * dw
		r0  := sy * dw
		rp1 := clamp_coord(sy + 1, sh) * dw
		dy := sy * 2
		out_even := dy * dw
		for dx := 0; dx < dw; dx += 1 {
			ym1 := g_temp_horiz[rm1 + dx]
			y0  := g_temp_horiz[r0  + dx]
			yp1 := g_temp_horiz[rp1 + dx]
			dst[out_even + dx] = (ym1 + yp1) * E_SIDE + y0 * E_MID
			if dy + 1 < dh {
				dst[(dy + 1) * dw + dx] = (y0 + yp1) * O_HALF
			}
		}
	}
}

build_gaussian_pyramid :: proc "contextless" (pyr: ^Pyramid) {
	for lvl := 0; lvl < PYR_LEVELS - 1; lvl += 1 {
		cur := pyr.levels[lvl]
		nxt := pyr.levels[lvl + 1]
		src_slice := pyr.data[cur.offset : cur.offset + cur.width * cur.height]
		dst_slice := pyr.data[nxt.offset : nxt.offset + nxt.width * nxt.height]
		gaussian_downsample_2x(src_slice, cur.width, cur.height, dst_slice, nxt.width, nxt.height)
	}
}

build_laplacian_pyramid :: proc "contextless" (gauss: ^Pyramid, lap: ^Pyramid, scratch: []F32x4) {
	for lvl := 0; lvl < PYR_LEVELS - 1; lvl += 1 {
		cur := gauss.levels[lvl]
		nxt := gauss.levels[lvl + 1]
		n_pix := cur.width * cur.height
		nxt_slice := gauss.data[nxt.offset : nxt.offset + nxt.width * nxt.height]
		up_slice := scratch[0:n_pix]
		gaussian_upsample_2x(nxt_slice, nxt.width, nxt.height, up_slice, cur.width, cur.height)

		g_slice := gauss.data[cur.offset : cur.offset + n_pix]
		l_slice := lap.data[cur.offset : cur.offset + n_pix]
		for i := 0; i < n_pix; i += 1 {
			l_slice[i] = g_slice[i] - up_slice[i]
		}
	}

	top := gauss.levels[PYR_LEVELS - 1]
	top_n := top.width * top.height
	copy(lap.data[top.offset : top.offset + top_n], gauss.data[top.offset : top.offset + top_n])
}

// Keep unused simd import referenced if needed
_ :: simd.abs
