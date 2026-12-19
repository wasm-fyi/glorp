package main

import "core:simd"

Pyramid :: struct {
	raw:    [PYR_PIXELS]u8,
	smooth: [PYR_PIXELS]u8,
	tmp:    [IMG_W * IMG_H]i32,
}

// Evaluates a richly cornered calibration/feature pattern at continuous world coords (wx, wy).
sample_world_scene :: proc "contextless" (wx, wy: f32) -> f32 {
	// Background smooth gradient
	val := 36.0 + 0.35 * wx + 0.25 * wy

	// 1. Multi-frequency checkerboard block in top-left quadrant
	if wx >= 18 && wx < 60 && wy >= 18 && wy < 60 {
		cx := i32((wx - 18.0) / 7.0)
		cy := i32((wy - 18.0) / 7.0)
		if ((cx ~ cy) & 1) != 0 {
			val = 215.0
		} else {
			val = 35.0
		}
	}

	// 2. Stepped L-bracket & nested fiducial squares in top-right quadrant
	if wx >= 68 && wx < 114 && wy >= 16 && wy < 62 {
		val = 45.0
		if (wx >= 74 && wx < 108 && wy >= 22 && wy < 56) { val = 225.0 }
		if (wx >= 81 && wx < 101 && wy >= 29 && wy < 49) { val = 40.0 }
		if (wx >= 87 && wx < 95 && wy >= 35 && wy < 43) { val = 235.0 }
	}

	// 3. Concentric rotated diamonds & crisp corners in bottom-left
	dx1 := fabs_f32(wx - 40.0)
	dy1 := fabs_f32(wy - 88.0)
	d_manh := dx1 + dy1
	if d_manh < 24.0 {
		band := i32(d_manh / 5.0) & 1
		val = band != 0 ? 220.0 : 48.0
	}

	// 4. Grid of high-contrast dots & crosses in bottom-right
	if wx >= 66 && wx < 116 && wy >= 68 && wy < 116 {
		lx := i32(wx - 66.0) % 12
		ly := i32(wy - 68.0) % 12
		if (lx >= 3 && lx <= 7 && ly >= 3 && ly <= 7) {
			val = 230.0
		} else {
			val = 58.0
		}
	}

	// 5. Crisp diagonal corner wedges near center
	if wx >= 50 && wx < 78 && wy >= 52 && wy < 76 {
		if (wx - 50.0) > (wy - 52.0) * 1.15 {
			val = 195.0
		} else {
			val = 65.0
		}
	}

	return val
}

// Renders transformed view of world scene into octave 0 using 2x2 supersampled bilinear integration.
synthesize_transformed_view :: proc "contextless" (pyr: ^Pyramid, angle: f32, scale: f32, tx: f32, ty: f32) {
	s, c := sin_cos_f32(-angle)
	inv_scale := 1.0 / scale
	cx: f32 = 64.0
	cy: f32 = 64.0

	for y in 0..<IMG_H {
		for x in 0..<IMG_W {
			acc: f32 = 0.0
			// 2x2 subpixel antialiasing
			for sy in 0..<2 {
				for sx in 0..<2 {
					px := f32(x) + 0.25 + 0.5 * f32(sx) - cx - tx
					py := f32(y) + 0.25 + 0.5 * f32(sy) - cy - ty
					wx := (px * c - py * s) * inv_scale + cx
					wy := (px * s + py * c) * inv_scale + cy
					acc += sample_world_scene(wx, wy)
				}
			}
			v := i32(acc * 0.25 + 0.5)
			if v < 0 { v = 0 }
			if v > 255 { v = 255 }
			pyr.raw[y * IMG_W + x] = u8(v)
		}
	}
}

// Separable 5-tap Gaussian [1, 4, 6, 4, 1] / 16 using SIMD128 #simd[4]i32 arithmetic.
gaussian_smooth_5x5 :: proc "contextless" (src: []u8, dst: []u8, tmp: []i32, w, h: int) {
	// Horizontal pass in batches of 4 pixels where safe
	for y in 0..<h {
		row := y * w
		for x in 0..<w {
			x0 := x - 2; if x0 < 0 { x0 = 0 }
			x1 := x - 1; if x1 < 0 { x1 = 0 }
			x3 := x + 1; if x3 >= w { x3 = w - 1 }
			x4 := x + 2; if x4 >= w { x4 = w - 1 }
			tmp[row + x] = i32(src[row + x0]) + 4*i32(src[row + x1]) + 6*i32(src[row + x]) + 4*i32(src[row + x3]) + i32(src[row + x4])
		}
	}

	// Vertical pass vectorized across 4 columns at a time with #simd[4]i32
	v_w1 := #simd[4]i32{1, 1, 1, 1}
	v_w4 := #simd[4]i32{4, 4, 4, 4}
	v_w6 := #simd[4]i32{6, 6, 6, 6}
	v_bias := #simd[4]i32{128, 128, 128, 128}
	_ = v_w1

	for y in 0..<h {
		y0 := y - 2; if y0 < 0 { y0 = 0 }
		y1 := y - 1; if y1 < 0 { y1 = 0 }
		y3 := y + 1; if y3 >= h { y3 = h - 1 }
		y4 := y + 2; if y4 >= h { y4 = h - 1 }

		r0 := y0 * w
		r1 := y1 * w
		r2 := y * w
		r3 := y3 * w
		r4 := y4 * w

		x := 0
		for ; x + 4 <= w; x += 4 {
			p0 := #simd[4]i32{tmp[r0 + x], tmp[r0 + x + 1], tmp[r0 + x + 2], tmp[r0 + x + 3]}
			p1 := #simd[4]i32{tmp[r1 + x], tmp[r1 + x + 1], tmp[r1 + x + 2], tmp[r1 + x + 3]}
			p2 := #simd[4]i32{tmp[r2 + x], tmp[r2 + x + 1], tmp[r2 + x + 2], tmp[r2 + x + 3]}
			p3 := #simd[4]i32{tmp[r3 + x], tmp[r3 + x + 1], tmp[r3 + x + 2], tmp[r3 + x + 3]}
			p4 := #simd[4]i32{tmp[r4 + x], tmp[r4 + x + 1], tmp[r4 + x + 2], tmp[r4 + x + 3]}

			sum := p0 + p1 * v_w4 + p2 * v_w6 + p3 * v_w4 + p4 + v_bias
			out := simd.shr(sum, #simd[4]u32{8, 8, 8, 8})

			arr := transmute([4]i32)out
			for k in 0..<4 {
				v := arr[k]
				if v < 0 { v = 0 }
				if v > 255 { v = 255 }
				dst[r2 + x + k] = u8(v)
			}
		}
		for ; x < w; x += 1 {
			v := (tmp[r0 + x] + 4*tmp[r1 + x] + 6*tmp[r2 + x] + 4*tmp[r3 + x] + tmp[r4 + x] + 128) >> 8
			if v < 0 { v = 0 }
			if v > 255 { v = 255 }
			dst[r2 + x] = u8(v)
		}
	}
}

build_pyramid :: proc "contextless" (pyr: ^Pyramid) {
	dims := LEVEL_DIMS
	offs := LEVEL_OFFS

	// Smooth octave 0
	gaussian_smooth_5x5(pyr.raw[offs[0]:offs[0]+dims[0]*dims[0]], pyr.smooth[offs[0]:offs[0]+dims[0]*dims[0]], pyr.tmp[:], dims[0], dims[0])

	for lvl in 1..<NUM_OCTAVES {
		pw := dims[lvl - 1]
		cw := dims[lvl]
		poff := offs[lvl - 1]
		coff := offs[lvl]

		// 2x decimation from previous smoothed octave (equivalent to Gaussian pyrDown)
		for y in 0..<cw {
			sy := y * 2
			for x in 0..<cw {
				sx := x * 2
				pyr.raw[coff + y * cw + x] = pyr.smooth[poff + sy * pw + sx]
			}
		}
		gaussian_smooth_5x5(pyr.raw[coff:coff+cw*cw], pyr.smooth[coff:coff+cw*cw], pyr.tmp[:], cw, cw)
	}
}
