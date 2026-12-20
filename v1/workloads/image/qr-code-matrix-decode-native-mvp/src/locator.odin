package main

import "core:simd"

FinderCand :: struct {
	x:           f32,
	y:           f32,
	module_size: f32,
	count:       i32,
}

LocatorScratch :: struct {
	sat:      [(IMG_W + 1) * (IMG_H + 1)]i32,
	bin:      [N_PIX]u8, // 1 = dark, 0 = light
	cands:    [32]FinderCand,
	num_cand: int,
}

// Solves 4-point homography H mapping src_pts[i] -> dst_pts[i] via 8x8 partial-pivoted Gauss elimination.
solve_homography_4pt :: proc "contextless" (src_pts: []Point2f, dst_pts: []Point2f) -> (Mat3, bool) {
	A: [8][9]f64
	for i in 0..<4 {
		x := f64(src_pts[i].x)
		y := f64(src_pts[i].y)
		u := f64(dst_pts[i].x)
		v := f64(dst_pts[i].y)

		r0 := i * 2
		r1 := i * 2 + 1
		A[r0] = [9]f64{x, y, 1, 0, 0, 0, -u * x, -u * y, u}
		A[r1] = [9]f64{0, 0, 0, x, y, 1, -v * x, -v * y, v}
	}

	for col in 0..<8 {
		piv := col
		best := fabs_f64(A[col][col])
		for row in (col + 1)..<8 {
			v := fabs_f64(A[row][col])
			if v > best {
				best = v
				piv = row
			}
		}
		if best < 1.0e-12 {
			return Mat3{}, false
		}
		if piv != col {
			tmp := A[col]
			A[col] = A[piv]
			A[piv] = tmp
		}
		inv_diag := 1.0 / A[col][col]
		for j in col..<9 {
			A[col][j] *= inv_diag
		}
		for row in 0..<8 {
			if row == col { continue }
			f := A[row][col]
			if f == 0.0 { continue }
			for j in col..<9 {
				A[row][j] -= f * A[col][j]
			}
		}
	}

	h := Mat3{m = [9]f64{
		A[0][8], A[1][8], A[2][8],
		A[3][8], A[4][8], A[5][8],
		A[6][8], A[7][8], 1.0,
	}}
	return h, true
}

// SIMD128 adaptive local box-mean thresholding (17x17 window using SAT + #simd[4]i32 lanes).
adaptive_threshold_simd :: proc "contextless" (img: ^[N_PIX]u8, sc: ^LocatorScratch) {
	SW :: IMG_W + 1
	for x in 0..<SW { sc.sat[x] = 0 }
	for y in 0..=IMG_H { sc.sat[y * SW] = 0 }

	for y in 0..<IMG_H {
		rsum: i32 = 0
		row := y * IMG_W
		s_prev := y * SW
		s_cur := (y + 1) * SW
		for x in 0..<IMG_W {
			rsum += i32(img[row + x])
			sc.sat[s_cur + x + 1] = sc.sat[s_prev + x + 1] + rsum
		}
	}

	R :: 9 // 19x19 window
	v_bias := #simd[4]i32{8, 8, 8, 8}
	for y in 0..<IMG_H {
		y0 := y - R; if y0 < 0 { y0 = 0 }
		y1 := y + R + 1; if y1 > IMG_H { y1 = IMG_H }
		dy := i32(y1 - y0)
		s0 := y0 * SW
		s1 := y1 * SW
		row := y * IMG_W

		x := 0
		for ; x + 4 <= IMG_W; x += 4 {
			if x >= R && x + 4 + R <= IMG_W {
				x0 := x - R
				x1 := x + R + 1
				area := #simd[4]i32{dy * (2*R + 1), dy * (2*R + 1), dy * (2*R + 1), dy * (2*R + 1)}
				a := #simd[4]i32{sc.sat[s1+x1], sc.sat[s1+x1+1], sc.sat[s1+x1+2], sc.sat[s1+x1+3]}
				b := #simd[4]i32{sc.sat[s0+x1], sc.sat[s0+x1+1], sc.sat[s0+x1+2], sc.sat[s0+x1+3]}
				c := #simd[4]i32{sc.sat[s1+x0], sc.sat[s1+x0+1], sc.sat[s1+x0+2], sc.sat[s1+x0+3]}
				d := #simd[4]i32{sc.sat[s0+x0], sc.sat[s0+x0+1], sc.sat[s0+x0+2], sc.sat[s0+x0+3]}
				win_sum := a - b - c + d
				pix := #simd[4]i32{i32(img[row+x]), i32(img[row+x+1]), i32(img[row+x+2]), i32(img[row+x+3])}
				// Dark if pix * area < win_sum - 8 * area
				lhs := (pix + v_bias) * area
				dark_mask := simd.lanes_lt(lhs, win_sum)
				arr := transmute([4]i32)dark_mask
				for k in 0..<4 {
					sc.bin[row + x + k] = arr[k] != 0 ? 1 : 0
				}
			} else {
				for k in 0..<4 {
					xx := x + k
					x0 := xx - R; if x0 < 0 { x0 = 0 }
					x1 := xx + R + 1; if x1 > IMG_W { x1 = IMG_W }
					area := dy * i32(x1 - x0)
					wsum := sc.sat[s1 + x1] - sc.sat[s0 + x1] - sc.sat[s1 + x0] + sc.sat[s0 + x0]
					sc.bin[row + xx] = (i32(img[row + xx]) + 8) * area < wsum ? 1 : 0
				}
			}
		}
	}
}

check_finder_ratio :: proc "contextless" (counts: [5]i32) -> (f32, bool) {
	total := counts[0] + counts[1] + counts[2] + counts[3] + counts[4]
	if total < 7 { return 0, false }
	mod_size := f32(total) / 7.0
	max_var := mod_size * 0.55

	if fabs_f32(f32(counts[0]) - mod_size) >= max_var { return 0, false }
	if fabs_f32(f32(counts[1]) - mod_size) >= max_var { return 0, false }
	if fabs_f32(f32(counts[2]) - 3.0 * mod_size) >= 3.0 * max_var { return 0, false }
	if fabs_f32(f32(counts[3]) - mod_size) >= max_var { return 0, false }
	if fabs_f32(f32(counts[4]) - mod_size) >= max_var { return 0, false }
	return mod_size, true
}

cross_check_vertical :: proc "contextless" (bin: ^[N_PIX]u8, start_y, cx, max_center, orig_total: i32) -> (f32, bool) {
	if cx < 0 || cx >= IMG_W || start_y < 0 || start_y >= IMG_H { return 0, false }
	if bin[start_y * IMG_W + cx] != 1 { return 0, false }

	counts: [5]i32
	y := start_y
	for y >= 0 && bin[y * IMG_W + cx] == 1 { counts[2] += 1; y -= 1 }
	if y < 0 { return 0, false }
	for y >= 0 && bin[y * IMG_W + cx] == 0 && counts[1] <= max_center { counts[1] += 1; y -= 1 }
	if y < 0 || counts[1] > max_center { return 0, false }
	for y >= 0 && bin[y * IMG_W + cx] == 1 && counts[0] <= max_center { counts[0] += 1; y -= 1 }
	if counts[0] > max_center { return 0, false }

	y = start_y + 1
	for y < IMG_H && bin[y * IMG_W + cx] == 1 { counts[2] += 1; y += 1 }
	if y >= IMG_H { return 0, false }
	for y < IMG_H && bin[y * IMG_W + cx] == 0 && counts[3] <= max_center { counts[3] += 1; y += 1 }
	if y >= IMG_H || counts[3] > max_center { return 0, false }
	for y < IMG_H && bin[y * IMG_W + cx] == 1 && counts[4] <= max_center { counts[4] += 1; y += 1 }
	if counts[4] > max_center { return 0, false }

	tot := counts[0] + counts[1] + counts[2] + counts[3] + counts[4]
	if 5 * abs(tot - orig_total) >= 2 * orig_total { return 0, false }

	_, ok := check_finder_ratio(counts)
	if !ok { return 0, false }
	cy := f32(y - counts[4] - counts[3]) - f32(counts[2]) * 0.5
	return cy, true
}

cross_check_diagonal :: proc "contextless" (bin: ^[N_PIX]u8, cy, cx, max_center, orig_total: i32) -> bool {
	if cx < 0 || cx >= IMG_W || cy < 0 || cy >= IMG_H { return false }
	if bin[cy * IMG_W + cx] != 1 { return false }

	counts: [5]i32
	i := i32(0)
	for cy - i >= 0 && cx - i >= 0 && bin[(cy - i) * IMG_W + (cx - i)] == 1 { counts[2] += 1; i += 1 }
	if cy - i < 0 || cx - i < 0 { return false }
	for cy - i >= 0 && cx - i >= 0 && bin[(cy - i) * IMG_W + (cx - i)] == 0 && counts[1] <= max_center { counts[1] += 1; i += 1 }
	if cy - i < 0 || cx - i < 0 { return false }
	for cy - i >= 0 && cx - i >= 0 && bin[(cy - i) * IMG_W + (cx - i)] == 1 && counts[0] <= max_center { counts[0] += 1; i += 1 }

	i = 1
	for cy + i < IMG_H && cx + i < IMG_W && bin[(cy + i) * IMG_W + (cx + i)] == 1 { counts[2] += 1; i += 1 }
	if cy + i >= IMG_H || cx + i >= IMG_W { return false }
	for cy + i < IMG_H && cx + i < IMG_W && bin[(cy + i) * IMG_W + (cx + i)] == 0 && counts[3] <= max_center { counts[3] += 1; i += 1 }
	if cy + i >= IMG_H || cx + i >= IMG_W { return false }
	for cy + i < IMG_H && cx + i < IMG_W && bin[(cy + i) * IMG_W + (cx + i)] == 1 && counts[4] <= max_center { counts[4] += 1; i += 1 }

	tot := counts[0] + counts[1] + counts[2] + counts[3] + counts[4]
	if 5 * abs(tot - orig_total) >= 2 * orig_total { return false }
	_, ok := check_finder_ratio(counts)
	return ok
}

add_finder_candidate :: proc "contextless" (sc: ^LocatorScratch, cx, cy, mod_size: f32) {
	for i in 0..<sc.num_cand {
		c := &sc.cands[i]
		dx := fabs_f32(c.x - cx)
		dy := fabs_f32(c.y - cy)
		dm := fabs_f32(c.module_size - mod_size)
		if dx < mod_size * 2.5 && dy < mod_size * 2.5 && dm < mod_size * 1.2 {
			n := f32(c.count)
			c.x = (c.x * n + cx) / (n + 1.0)
			c.y = (c.y * n + cy) / (n + 1.0)
			c.module_size = (c.module_size * n + mod_size) / (n + 1.0)
			c.count += 1
			return
		}
	}
	if sc.num_cand < len(sc.cands) {
		sc.cands[sc.num_cand] = FinderCand{x = cx, y = cy, module_size = mod_size, count = 1}
		sc.num_cand += 1
	}
}

// Scans binarized image for 1:1:3:1:1 finder patterns and returns ordered (TL, TR, BL) + avg module size.
find_qr_finder_corners :: proc "contextless" (sc: ^LocatorScratch) -> (tl, tr, bl: Point2f, mod_size: f32, ok: bool) {
	sc.num_cand = 0

	for y := 2; y < IMG_H - 2; y += 1 {
		counts: [5]i32
		state := 0
		row := y * IMG_W

		for x in 0..<IMG_W {
			is_dark := sc.bin[row + x] == 1
			if is_dark {
				if (state & 1) == 1 {
					state += 1
				}
				counts[state] += 1
			} else {
				if (state & 1) == 0 {
					if state == 4 {
						if ms, rok := check_finder_ratio(counts); rok {
							tot := counts[0] + counts[1] + counts[2] + counts[3] + counts[4]
							cx := f32(x - int(counts[4] + counts[3])) - f32(counts[2]) * 0.5
							if cy, vok := cross_check_vertical(&sc.bin, i32(y), i32(cx + 0.5), counts[2], tot); vok {
								if cross_check_diagonal(&sc.bin, i32(cy + 0.5), i32(cx + 0.5), counts[2], tot) {
									add_finder_candidate(sc, cx, cy, ms)
								}
							}
							counts = [5]i32{counts[2], counts[3], counts[4], 1, 0}
							state = 3
						} else {
							counts = [5]i32{counts[2], counts[3], counts[4], 1, 0}
							state = 3
						}
					} else {
						state += 1
						counts[state] += 1
					}
				} else {
					counts[state] += 1
				}
			}
		}
	}

	if sc.num_cand < 3 {
		return {}, {}, {}, 0, false
	}

	// Pick top 3 candidates by hit count
	for i in 0..<min(3, sc.num_cand) {
		best := i
		for j in (i + 1)..<sc.num_cand {
			if sc.cands[j].count > sc.cands[best].count {
				best = j
			}
		}
		if best != i {
			tmp := sc.cands[i]
			sc.cands[i] = sc.cands[best]
			sc.cands[best] = tmp
		}
	}

	p0 := Point2f{sc.cands[0].x, sc.cands[0].y}
	p1 := Point2f{sc.cands[1].x, sc.cands[1].y}
	p2 := Point2f{sc.cands[2].x, sc.cands[2].y}

	// Identify TL as the vertex opposite the longest side (hypotenuse)
	d01 := (p0.x - p1.x)*(p0.x - p1.x) + (p0.y - p1.y)*(p0.y - p1.y)
	d12 := (p1.x - p2.x)*(p1.x - p2.x) + (p1.y - p2.y)*(p1.y - p2.y)
	d02 := (p0.x - p2.x)*(p0.x - p2.x) + (p0.y - p2.y)*(p0.y - p2.y)

	a, b: Point2f
	if d12 >= d01 && d12 >= d02 {
		tl = p0; a = p1; b = p2
	} else if d02 >= d01 && d02 >= d12 {
		tl = p1; a = p0; b = p2
	} else {
		tl = p2; a = p0; b = p1
	}

	// Cross product (a - tl) x (b - tl) > 0 => a is TR, b is BL (in y-down image coords)
	cross := (a.x - tl.x) * (b.y - tl.y) - (a.y - tl.y) * (b.x - tl.x)
	if cross < 0 {
		tr = b
		bl = a
	} else {
		tr = a
		bl = b
	}

	mod_size = (sc.cands[0].module_size + sc.cands[1].module_size + sc.cands[2].module_size) / 3.0
	return tl, tr, bl, mod_size, true
}

// Refines alignment pattern center (dark 1x1 core surrounded by light ring) near predicted point.
find_alignment_center :: proc "contextless" (sc: ^LocatorScratch, est: Point2f, mod_size: f32) -> (Point2f, bool) {
	r_search := int(mod_size * 2.5 + 2.0)
	cx0 := int(est.x + 0.5)
	cy0 := int(est.y + 0.5)

	best_score: f32 = -1.0e9
	best_pt := est
	found := false

	step := max(1, int(mod_size * 0.6))
	_ = step
	for dy in -r_search..=r_search {
		py := cy0 + dy
		if py < 3 || py >= IMG_H - 3 { continue }
		for dx in -r_search..=r_search {
			px := cx0 + dx
			if px < 3 || px >= IMG_W - 3 { continue }
			if sc.bin[py * IMG_W + px] != 1 { continue }

			// Check 5-module alignment bullseye signature: dark(0), light(+/-1.2m), dark(+/-2.0m)
			m1 := int(mod_size * 1.1 + 0.5)
			m2 := int(mod_size * 2.0 + 0.5)
			if px - m2 < 0 || px + m2 >= IMG_W || py - m2 < 0 || py + m2 >= IMG_H { continue }

			ring1_light := (1 - int(sc.bin[py * IMG_W + (px - m1)])) +
			               (1 - int(sc.bin[py * IMG_W + (px + m1)])) +
			               (1 - int(sc.bin[(py - m1) * IMG_W + px])) +
			               (1 - int(sc.bin[(py + m1) * IMG_W + px]))
			ring2_dark := int(sc.bin[py * IMG_W + (px - m2)]) +
			              int(sc.bin[py * IMG_W + (px + m2)]) +
			              int(sc.bin[(py - m2) * IMG_W + px]) +
			              int(sc.bin[(py + m2) * IMG_W + px])

			if ring1_light >= 3 && ring2_dark >= 3 {
				dist_pen := fabs_f32(f32(dx)) + fabs_f32(f32(dy))
				score := f32(ring1_light + ring2_dark) * 10.0 - dist_pen * 0.5
				if score > best_score {
					best_score = score
					best_pt = Point2f{f32(px) + 0.5, f32(py) + 0.5}
					found = true
				}
			}
		}
	}
	return best_pt, found
}

// Finds subpixel dark->light transition along ray start + t * dir for t in [t_min, t_max].
find_edge_transition :: proc "contextless" (
	sc: ^LocatorScratch,
	start: Point2f,
	dir: Point2f,
	t_min: f32,
	t_max: f32,
) -> (Point2f, bool) {
	steps := 48
	dt := (t_max - t_min) / f32(steps)
	prev_dark := true
	for s in 0..=steps {
		t := t_min + f32(s) * dt
		px := start.x + dir.x * t
		py := start.y + dir.y * t
		ix := int(px)
		iy := int(py)
		if ix < 0 || ix >= IMG_W || iy < 0 || iy >= IMG_H { continue }
		dark := sc.bin[iy * IMG_W + ix] == 1
		if s > 0 && prev_dark && !dark {
			t_mid := t - 0.5 * dt
			return Point2f{start.x + dir.x * t_mid, start.y + dir.y * t_mid}, true
		}
		prev_dark = dark
	}
	return start, false
}

line_intersect :: proc "contextless" (a0, a1, b0, b1: Point2f) -> (Point2f, bool) {
	dax := f64(a1.x - a0.x)
	day := f64(a1.y - a0.y)
	dbx := f64(b1.x - b0.x)
	dby := f64(b1.y - b0.y)
	denom := dax * dby - day * dbx
	if fabs_f64(denom) < 1.0e-6 { return {}, false }
	t := (f64(b0.x - a0.x) * dby - f64(b0.y - a0.y) * dbx) / denom
	return Point2f{f32(f64(a0.x) + t * dax), f32(f64(a0.y) + t * day)}, true
}

// Samples the NxN QR module grid from the camera image using the solved perspective homography.
sample_qr_grid :: proc "contextless" (
	sc: ^LocatorScratch,
	spec: QrVersionSpec,
	tl, tr, bl: Point2f,
	mod_size: f32,
	out_qr: ^QrMatrix,
) -> bool {
	n := f32(spec.dim)
	src_pts: [4]Point2f
	dst_pts: [4]Point2f

	src_pts[0] = Point2f{3.5, 3.5}
	src_pts[1] = Point2f{n - 3.5, 3.5}
	src_pts[2] = Point2f{3.5, n - 3.5}

	dst_pts[0] = tl
	dst_pts[1] = tr
	dst_pts[2] = bl

	if spec.align_pos > 0 {
		// Version 2 / 3: use detected alignment pattern center at (align_pos + 0.5, align_pos + 0.5)
		ap := f32(spec.align_pos) + 0.5
		src_pts[3] = Point2f{ap, ap}
		ratio := (ap - 3.5) / (n - 7.0)
		est := Point2f{
			tl.x + ((tr.x - tl.x) + (bl.x - tl.x)) * ratio,
			tl.y + ((tr.y - tl.y) + (bl.y - tl.y)) * ratio,
		}
		aligned, aok := find_alignment_center(sc, est, mod_size)
		dst_pts[3] = aok ? aligned : est
	} else {
		// Version 1: trace outer right edge of TR finder (col=n) and bottom edge of BL finder (row=n)
		// and intersect them to recover true perspective corner (n, n).
		ux := tr.x - tl.x
		uy := tr.y - tl.y
		ulen := sqrt_f32(ux * ux + uy * uy)
		vx := bl.x - tl.x
		vy := bl.y - tl.y
		vlen := sqrt_f32(vx * vx + vy * vy)
		if ulen < 10.0 || vlen < 10.0 { return false }

		udir := Point2f{ux / ulen, uy / ulen}
		vdir := Point2f{vx / vlen, vy / vlen}
		ms_u := ulen / (n - 7.0)
		ms_v := vlen / (n - 7.0)

		r0, ok_r0 := find_edge_transition(sc, Point2f{tr.x - vdir.x * (2.0 * ms_v), tr.y - vdir.y * (2.0 * ms_v)}, udir, 2.2 * ms_u, 4.8 * ms_u)
		r1, ok_r1 := find_edge_transition(sc, Point2f{tr.x + vdir.x * (2.0 * ms_v), tr.y + vdir.y * (2.0 * ms_v)}, udir, 2.2 * ms_u, 4.8 * ms_u)
		b0, ok_b0 := find_edge_transition(sc, Point2f{bl.x - udir.x * (2.0 * ms_u), bl.y - udir.y * (2.0 * ms_u)}, vdir, 2.2 * ms_v, 4.8 * ms_v)
		b1, ok_b1 := find_edge_transition(sc, Point2f{bl.x + udir.x * (2.0 * ms_u), bl.y + udir.y * (2.0 * ms_u)}, vdir, 2.2 * ms_v, 4.8 * ms_v)

		if ok_r0 && ok_r1 && ok_b0 && ok_b1 {
			if br, iok := line_intersect(r0, r1, b0, b1); iok {
				src_pts[3] = Point2f{n, n}
				dst_pts[3] = br
			} else {
				src_pts[3] = Point2f{n - 3.5, n - 3.5}
				dst_pts[3] = Point2f{tr.x + bl.x - tl.x, tr.y + bl.y - tl.y}
			}
		} else {
			src_pts[3] = Point2f{n - 3.5, n - 3.5}
			dst_pts[3] = Point2f{tr.x + bl.x - tl.x, tr.y + bl.y - tl.y}
		}
	}

	h, ok := solve_homography_4pt(src_pts[:], dst_pts[:])
	if !ok { return false }

	init_qr_function_patterns(out_qr, spec)

	for r in 0..<spec.dim {
		my := f64(r) + 0.5
		for c in 0..<spec.dim {
			mx := f64(c) + 0.5
			w := h.m[6] * mx + h.m[7] * my + h.m[8]
			ix := int((h.m[0] * mx + h.m[1] * my + h.m[2]) / w)
			iy := int((h.m[3] * mx + h.m[4] * my + h.m[5]) / w)
			dark: u8 = 0
			if ix >= 0 && ix < IMG_W && iy >= 0 && iy < IMG_H {
				dark = sc.bin[iy * IMG_W + ix]
			}
			out_qr.mods[r * spec.dim + c] = dark
		}
	}

	return true
}
