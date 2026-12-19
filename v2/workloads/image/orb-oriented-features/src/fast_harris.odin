package main

// 16-pixel Bresenham circle of radius 3 for FAST-9
FAST_DX := [16]i32{ 0,  1,  2,  3, 3, 3, 2, 1, 0, -1, -2, -3, -3, -3, -2, -1}
FAST_DY := [16]i32{-3, -3, -2, -1, 0, 1, 2, 3, 3,  3,  2,  1,  0, -1, -2, -3}

FastScratch :: struct {
	score: [IMG_W * IMG_H]i32,
}

detect_fast_harris_orb :: proc "contextless" (
	pyr: ^Pyramid,
	scratch: ^FastScratch,
	out_set: ^FeatureSet,
) {
	out_set.count = 0
	dims := LEVEL_DIMS
	offs := LEVEL_OFFS
	max_per_octave := [NUM_OCTAVES]int{56, 36, 22, 14}
	thresh: i32 = 22
	border := 8 // leave margin for rBRIEF patch rotation

	for lvl in 0..<NUM_OCTAVES {
		w := dims[lvl]
		h := dims[lvl]
		if w <= border * 2 + 2 { continue }

		raw := pyr.raw[offs[lvl]:offs[lvl] + w * h]

		// Zero FAST score map
		for i in 0..<(w * h) {
			scratch.score[i] = 0
		}

		// 1. FAST-9 corner detection
		for y in 3..<(h - 3) {
			for x in 3..<(w - 3) {
				center := i32(raw[y * w + x])
				hi := center + thresh
				lo := center - thresh

				// Fast 4-compass rejection (indices 0, 4, 8, 12)
				c0 := i32(raw[(y + int(FAST_DY[0])) * w + (x + int(FAST_DX[0]))])
				c4 := i32(raw[(y + int(FAST_DY[4])) * w + (x + int(FAST_DX[4]))])
				c8 := i32(raw[(y + int(FAST_DY[8])) * w + (x + int(FAST_DX[8]))])
				c12 := i32(raw[(y + int(FAST_DY[12])) * w + (x + int(FAST_DX[12]))])

				hi_cnt := i32(c0 > hi) + i32(c4 > hi) + i32(c8 > hi) + i32(c12 > hi)
				lo_cnt := i32(c0 < lo) + i32(c4 < lo) + i32(c8 < lo) + i32(c12 < lo)
				if hi_cnt < 3 && lo_cnt < 3 { continue }

				// Full 16-pixel arc check (contiguous >= 9)
				bright_run := 0
				dark_run := 0
				max_bright := 0
				max_dark := 0
				sad_bright: i32 = 0
				sad_dark: i32 = 0

				for k in 0..<25 { // wrap around 16 + 9
					idx := k & 15
					p := i32(raw[(y + int(FAST_DY[idx])) * w + (x + int(FAST_DX[idx]))])
					if p > hi {
						bright_run += 1
						if bright_run > max_bright { max_bright = bright_run }
					} else {
						bright_run = 0
					}
					if p < lo {
						dark_run += 1
						if dark_run > max_dark { max_dark = dark_run }
					} else {
						dark_run = 0
					}
					if k < 16 {
						if p > hi { sad_bright += p - hi }
						if p < lo { sad_dark += lo - p }
					}
				}

				if max_bright >= 9 {
					scratch.score[y * w + x] = sad_bright
				} else if max_dark >= 9 {
					scratch.score[y * w + x] = sad_dark
				}
			}
		}

		// 2. 3x3 NMS + Harris cornerness score + Rosin intensity centroid orientation
		lvl_start := out_set.count
		for y in border..<(h - border) {
			for x in border..<(w - border) {
				sc := scratch.score[y * w + x]
				if sc == 0 { continue }

				is_max := true
				for dy in -1..=1 {
					for dx in -1..=1 {
						if dx == 0 && dy == 0 { continue }
						if scratch.score[(y + dy) * w + (x + dx)] > sc {
							is_max = false
							break
						}
					}
					if !is_max { break }
				}
				if !is_max { continue }

				// Harris 5x5 structure tensor on raw image
				sxx: f32 = 0.0
				syy: f32 = 0.0
				sxy: f32 = 0.0
				for wy in -2..=2 {
					for wx in -2..=2 {
						px := x + wx
						py := y + wy
						ix := f32(i32(raw[py * w + px + 1]) - i32(raw[py * w + px - 1])) * 0.5
						iy := f32(i32(raw[(py + 1) * w + px]) - i32(raw[(py - 1) * w + px])) * 0.5
						sxx += ix * ix
						syy += iy * iy
						sxy += ix * iy
					}
				}
				det := sxx * syy - sxy * sxy
				tr := sxx + syy
				harris := det - 0.04 * tr * tr
				if harris <= 10.0 { continue }

				// Intensity centroid over circular patch of radius 6
				m10: f32 = 0.0
				m01: f32 = 0.0
				for cy in -6..=6 {
					for cx in -6..=6 {
						if cx * cx + cy * cy <= 36 {
							intensity := f32(raw[(y + cy) * w + (x + cx)])
							m10 += f32(cx) * intensity
							m01 += f32(cy) * intensity
						}
					}
				}
				mag := sqrt_f32(m10 * m10 + m01 * m01)
				acos: f32 = 1.0
				asin: f32 = 0.0
				if mag > 1.0e-3 {
					acos = m10 / mag
					asin = m01 / mag
				}

				kp := Keypoint{
					x = i32(x),
					y = i32(y),
					octave = i32(lvl),
					harris = harris,
					angle_cos = acos,
					angle_sin = asin,
				}

				// Insertion-keep top max_per_octave[lvl] keypoints sorted by Harris descending
				lvl_count := out_set.count - lvl_start
				cap := max_per_octave[lvl]
				if lvl_count < cap && out_set.count < MAX_KEYPOINTS {
					pos := out_set.count
					for pos > lvl_start && out_set.kp[pos - 1].harris < harris {
						out_set.kp[pos] = out_set.kp[pos - 1]
						pos -= 1
					}
					out_set.kp[pos] = kp
					out_set.count += 1
				} else if lvl_count > 0 && out_set.kp[out_set.count - 1].harris < harris {
					pos := out_set.count - 1
					for pos > lvl_start && out_set.kp[pos - 1].harris < harris {
						out_set.kp[pos] = out_set.kp[pos - 1]
						pos -= 1
					}
					out_set.kp[pos] = kp
				}
			}
		}
	}
}
