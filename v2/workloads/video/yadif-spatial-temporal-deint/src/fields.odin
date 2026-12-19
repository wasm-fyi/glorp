package main

sin_f32 :: #force_inline proc "contextless" (x_in: f32) -> f32 {
	PI :: 3.14159265358979323846
	TWO_PI :: 6.28318530717958647692
	x := x_in
	for x > PI { x -= TWO_PI }
	for x < -PI { x += TWO_PI }
	x2 := x * x
	return x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0 - x2 / 362880.0))))
}

cos_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	return sin_f32(x + 1.57079632679489661923)
}

abs_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	return x < 0 ? -x : x
}

// Synthesize a ground-truth progressive YUV420 frame at continuous time `t_half`
// (in half-frame units: t=0,1,2,3... so top field is t=2*f, bottom field is t=2*f+1).
// Features sharp diagonal edges, rotating wheel spokes, scrolling text-like bars,
// and moving textured objects to thoroughly exercise 5-angle YADIF edge detection.
synthesize_progressive_at :: proc "contextless" (t_half: int, dst: ^YuvFrame) #no_bounds_check {
	tf := f32(t_half) * 0.5

	// 1. Diagonal gradient + angled stripe background
	for y := 0; y < HEIGHT; y += 1 {
		fy := f32(y) / f32(HEIGHT)
		row := y * WIDTH
		for x := 0; x < WIDTH; x += 1 {
			fx := f32(x) / f32(WIDTH)
			// Fine diagonal grating (angle ~26 deg and ~-45 deg) to stress +/-1, +/-2 edge checks
			diag1 := ((x + y * 2 + t_half * 2) & 15) < 4 ? i32(36) : i32(0)
			diag2 := ((x * 2 - y + t_half * 3) & 31) < 5 ? i32(24) : i32(0)
			base := i32(34.0 + 92.0 * fx + 48.0 * fy) + diag1 + diag2
			dst.y[row + x] = clamp_u8(base)
		}
	}

	// 2. Rotating star / windmill with sharp 5-angle edges near center (80, 56)
	cx := 78.0 + tf * 2.5
	cy := 56.0 + sin_f32(tf * 0.5) * 6.0
	ang0 := tf * 0.28
	c0 := cos_f32(ang0)
	s0 := sin_f32(ang0)
	for y := 18; y < 96; y += 1 {
		dy := f32(y) - cy
		row := y * WIDTH
		for x := 34; x < 126; x += 1 {
			dx := f32(x) - cx
			r2 := dx * dx + dy * dy
			if r2 < 34.0 * 34.0 {
				rx := dx * c0 + dy * s0
				ry := -dx * s0 + dy * c0
				// Crossed diagonal blades + inner ring
				if abs_f32(rx) < 4.5 || abs_f32(ry) < 4.5 || (r2 > 22.0 * 22.0 && r2 < 27.0 * 27.0) {
					dst.y[row + x] = 228
				} else if r2 < 10.0 * 10.0 {
					dst.y[row + x] = 52
				}
			}
		}
	}

	// 3. Fast horizontally scrolling ticker blocks near bottom (tests motion-adaptive temporal bounds)
	scroll_x := t_half * 5
	for y := 96; y < 112; y += 1 {
		row := y * WIDTH
		for x := 0; x < WIDTH; x += 1 {
			sx := x + scroll_x
			blk := (sx / 12) & 3
			in_glyph := ((sx % 12) >= 2 && (sx % 12) <= 9) && (y >= 99 && y <= 108)
			if in_glyph {
				// Angled slash inside ticker glyphs
				local_x := (sx % 12) - 2
				local_y := y - 99
				if abs_i32(i32(local_x) - i32(local_y)) <= 1 || local_y == 0 || local_y == 9 {
					dst.y[row + x] = 238
				} else {
					dst.y[row + x] = 32
				}
			} else if blk == 0 {
				dst.y[row + x] = 28
			} else {
				dst.y[row + x] = 20
			}
		}
	}

	// 4. Bouncing diagonal diamond target on left
	dx0 := 22 + t_half * 3
	dy0 := 32 + abs_i32(i32((t_half * 4) % 36) - 18)
	for y := max_i32(0, i32(dy0) - 14); y <= min_i32(HEIGHT - 1, i32(dy0) + 14); y += 1 {
		row := int(y) * WIDTH
		adx_lim := 14 - abs_i32(y - i32(dy0))
		for x := max_i32(0, i32(dx0) - adx_lim); x <= min_i32(WIDTH - 1, i32(dx0) + adx_lim); x += 1 {
			edge := abs_i32(x - i32(dx0)) + abs_i32(y - i32(dy0))
			dst.y[row + int(x)] = edge >= 11 ? 240 : 185
		}
	}

	// 5. Chroma U / V 4:2:0 planes aligned with moving targets
	for y := 0; y < UV_H; y += 1 {
		row := y * UV_W
		for x := 0; x < UV_W; x += 1 {
			u := 118 + ((x * 2 + y + t_half * 2) & 31) - 16
			v := 134 - ((x - y * 2 + t_half * 3) & 31) + 16
			// Highlight windmill chroma
			wx := f32(x * 2) - cx
			wy := f32(y * 2) - cy
			if wx * wx + wy * wy < 32.0 * 32.0 {
				u = 88
				v = 186
			}
			// Highlight ticker chroma
			if y >= 48 && y < 56 {
				u = 168
				v = 104
			}
			dst.u[row + x] = clamp_u8(i32(u))
			dst.v[row + x] = clamp_u8(i32(v))
		}
	}
}

// Build an interlaced frame by combining Top field from t=2*idx and Bottom field from t=2*idx+1.
// Also retains the two progressive ground-truth frames for reference quality checks.
build_interlaced_pair :: proc "contextless" (frame_idx: int, interlaced: ^YuvFrame,
                                             ref_top: ^YuvFrame, ref_bot: ^YuvFrame) #no_bounds_check {
	synthesize_progressive_at(frame_idx * 2, ref_top)
	synthesize_progressive_at(frame_idx * 2 + 1, ref_bot)

	// Interlace Y plane (even rows from ref_top, odd rows from ref_bot)
	for y := 0; y < HEIGHT; y += 1 {
		src := (y & 1) == 0 ? ref_top : ref_bot
		row := y * WIDTH
		for x := 0; x < WIDTH; x += 1 {
			interlaced.y[row + x] = src.y[row + x]
		}
	}

	// Interlace 4:2:0 UV planes
	for y := 0; y < UV_H; y += 1 {
		src := (y & 1) == 0 ? ref_top : ref_bot
		row := y * UV_W
		for x := 0; x < UV_W; x += 1 {
			interlaced.u[row + x] = src.u[row + x]
			interlaced.v[row + x] = src.v[row + x]
		}
	}
}
