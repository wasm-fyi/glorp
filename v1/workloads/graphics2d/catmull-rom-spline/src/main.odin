package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 0x100000001b3
	}
	return acc
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

fabs :: proc "contextless" (v: f64) -> f64 {
	return v < 0.0 ? -v : v
}

verify_golden_splines :: proc "contextless" (checksum: ^u64) -> bool {
	// 1. Verify exact equivalence between Barry-Goldman pyramidal eval and cubic Hermite conversion
	p0 := Vec2{0.0, 0.0}
	p1 := Vec2{12.0, 35.0}
	p2 := Vec2{18.0, 36.0} // short tight inner span
	p3 := Vec2{95.0, -10.0}

	modes := [3]SplineAlpha{.Uniform, .Centripetal, .Chordal}
	for m in modes {
		seg := build_knot_segment(p0, p1, p2, p3, m)
		for k in 0 ..= 16 {
			u := f64(k) / 16.0
			bg := eval_barry_goldman(&seg, u)
			hm := eval_hermite(&seg, u)
			if fabs(bg.x - hm.x) > 1e-9 || fabs(bg.y - hm.y) > 1e-9 {
				return false
			}
			checksum^ = fnv1a64_u64(checksum^, u64(i64(hm.x * 1024.0)))
			checksum^ = fnv1a64_u64(checksum^, u64(i64(hm.y * 1024.0)))
		}
	}

	// 2. Classic hairpin test: uniform Catmull-Rom self-intersects on uneven spacing, centripetal does NOT
	hairpin := [6]Vec2{
		{0.0, 0.0},
		{100.0, 10.0},
		{101.0, 10.5}, // very short span adjacent to long spans -> triggers loop in Uniform!
		{20.0, 20.0},
		{25.0, 90.0},
		{110.0, 95.0},
	}

	tessellate_chain(hairpin[:], false, .Uniform, 0.05, &g_poly)
	uniform_hits := count_self_intersections(&g_poly)

	tessellate_chain(hairpin[:], false, .Centripetal, 0.05, &g_poly)
	centripetal_hits := count_self_intersections(&g_poly)

	if uniform_hits == 0 || centripetal_hits != 0 {
		return false
	}

	checksum^ = fnv1a64_u64(checksum^, u64(uniform_hits) << 32 | u64(g_poly.count))
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 14695981039346656037
	if !verify_golden_splines(&checksum) {
		return 0xDEAD0001
	}

	rng: u64 = 0x517cc1b727220a95
	ctrl: [20]Vec2

	for round in 0 ..< 16 {
		n_pts := 8 + int(round % 10)
		// Generate smooth star-like / organic closed & open paths with varying segment lengths
		for i in 0 ..< n_pts {
			r := 40.0 + f64(splitmix64(&rng) % 120)
			// Rational unit-circle approximation around polygon vertices
			angle_idx := i * 256 / n_pts
			quad := (angle_idx / 64) & 3
			frac := f64(angle_idx % 64) / 64.0
			cx, cy: f64
			switch quad {
			case 0:
				cx = 1.0 - frac
				cy = frac
			case 1:
				cx = -frac
				cy = 1.0 - frac
			case 2:
				cx = -1.0 + frac
				cy = -frac
			case 3:
				cx = frac
				cy = -1.0 + frac
			}
			norm := fsqrt_nr(cx * cx + cy * cy)
			ctrl[i] = Vec2{200.0 + r * (cx / norm), 200.0 + r * (cy / norm)}
		}

		closed := (round & 1) == 0
		tessellate_chain(ctrl[:n_pts], closed, .Centripetal, 0.12, &g_poly)

		arc_len := polyline_arc_length(&g_poly)
		area := polyline_signed_area(&g_poly)

		checksum = fnv1a64_u64(checksum, u64(g_poly.count))
		checksum = fnv1a64_u64(checksum, u64(i64(arc_len * 256.0)))
		checksum = fnv1a64_u64(checksum, u64(i64(area * 64.0)))

		for j: u32 = 0; j < g_poly.count; j += 4 {
			qx := u64(i64(g_poly.pts[j].x * 256.0))
			qy := u64(i64(g_poly.pts[j].y * 256.0))
			checksum = fnv1a64_u64(checksum, (qx << 32) ~ qy)
		}
	}

	return checksum
}
