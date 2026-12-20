package main

g_vw:   VWSimplifier
g_xs:   [MAX_VERTS]f64
g_ys:   [MAX_VERTS]f64
g_outx: [MAX_VERTS]f64
g_outy: [MAX_VERTS]f64

fnv1a64_u64 :: proc "contextless" (h, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 0x100000001b3
	}
	return acc
}

polygon_signed_area :: proc "contextless" (xs, ys: []f64, n: i32) -> f64 {
	if n < 3 do return 0.0
	sum: f64 = 0.0
	prev := n - 1
	for i: i32 = 0; i < n; i += 1 {
		sum += xs[prev] * ys[i] - xs[i] * ys[prev]
		prev = i
	}
	return abs_f64(sum) * 0.5
}

verify_kats :: proc "contextless" () -> bool {
	// KAT 1: Collinear interior vertices removed first (zero area), leaving exact endpoints
	xs1 := [5]f64{0, 2, 5, 8, 10}
	ys1 := [5]f64{0, 0, 0, 0, 0}
	vw_init(&g_vw, xs1[:], ys1[:], 5, false)
	res1 := vw_simplify(&g_vw, 2, 0.0)
	if !res1.monotonic_ok || res1.max_eff_area > 1e-12 {
		return false
	}
	cnt1 := vw_collect(&g_vw, g_outx[:], g_outy[:])
	if cnt1 != 2 || abs_f64(g_outx[0] - 0.0) > 1e-9 || abs_f64(g_outx[1] - 10.0) > 1e-9 {
		return false
	}

	// KAT 2: Monotonic effective area clamping test
	// Vertex 1 has triangle area 0.95 (smallest, since vertex 2 has area 3.55).
	// Once vertex 1 is removed, vertex 2's new triangle (0,0)-(2,0.1)-(10,0) has area 0.5 < 0.95,
	// which MUST be clamped to 0.95.
	xs2 := [4]f64{0, 1, 2, 10}
	ys2 := [4]f64{0, 1, 0.1, 0}
	vw_init(&g_vw, xs2[:], ys2[:], 4, false)
	res2 := vw_simplify(&g_vw, 2, 0.0)
	if !res2.monotonic_ok || abs_f64(res2.max_eff_area - 0.95) > 1e-9 {
		return false
	}

	// KAT 3: Closed square with collinear edge midpoints -> reduces to exact 4 corners, area preserved
	xs3 := [8]f64{0, 5, 10, 10, 10, 5, 0, 0}
	ys3 := [8]f64{0, 0, 0, 5, 10, 10, 10, 5}
	vw_init(&g_vw, xs3[:], ys3[:], 8, true)
	res3 := vw_simplify(&g_vw, 4, 0.0)
	if !res3.monotonic_ok || res3.max_eff_area > 1e-12 {
		return false
	}
	cnt3 := vw_collect(&g_vw, g_outx[:], g_outy[:])
	if cnt3 != 4 || abs_f64(polygon_signed_area(g_outx[:], g_outy[:], cnt3) - 100.0) > 1e-9 {
		return false
	}

	return true
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	if !verify_kats() {
		return 0xDEAD0001
	}

	acc: u64 = 14695981039346656037

	// 1. Open cartographic coastlines at 3 LOD ratios (50%, 15%, 5%) + threshold pass
	for i: i32 = 0; i < 20; i += 1 {
		seed := u64(0x2026121800000001) + u64(i) * 7919
		n := generate_coastline(g_xs[:], g_ys[:], 1025, seed)
		targets := [3]i32{n / 2, n / 7, n / 20}

		for t_idx: i32 = 0; t_idx < 3; t_idx += 1 {
			vw_init(&g_vw, g_xs[:], g_ys[:], n, false)
			res := vw_simplify(&g_vw, targets[t_idx], 0.0)
			if !res.monotonic_ok {
				return 0xDEAD0002
			}
			out_n := vw_collect(&g_vw, g_outx[:], g_outy[:])
			acc = fnv1a64_u64(acc, u64(out_n))
			acc = fnv1a64_u64(acc, u64(i64(res.max_eff_area * 1e4)))
			for k: i32 = 0; k < out_n; k += 1 {
				acc = fnv1a64_u64(acc, u64(i64(g_outx[k] * 1e4)))
				acc = fnv1a64_u64(acc, u64(i64(g_outy[k] * 1e4)))
			}
		}

		// Area-threshold decimation pass
		vw_init(&g_vw, g_xs[:], g_ys[:], n, false)
		res_t := vw_simplify(&g_vw, 2, 125.0)
		if !res_t.monotonic_ok {
			return 0xDEAD0003
		}
		out_t := vw_collect(&g_vw, g_outx[:], g_outy[:])
		acc = fnv1a64_u64(acc, u64(out_t))
	}

	// 2. Closed island polygons simplified to 10% and 3% vertex budgets
	for i: i32 = 0; i < 12; i += 1 {
		seed := u64(0xCAFEBABE12340000) + u64(i) * 104729
		n := generate_closed_island(g_xs[:], g_ys[:], 768, seed)
		for pct_idx: i32 = 0; pct_idx < 2; pct_idx += 1 {
			goal := i32(pct_idx == 0 ? n / 10 : n / 32)
			vw_init(&g_vw, g_xs[:], g_ys[:], n, true)
			res := vw_simplify(&g_vw, goal, 0.0)
			if !res.monotonic_ok {
				return 0xDEAD0004
			}
			out_n := vw_collect(&g_vw, g_outx[:], g_outy[:])
			area := polygon_signed_area(g_outx[:], g_outy[:], out_n)
			acc = fnv1a64_u64(acc, u64(out_n))
			acc = fnv1a64_u64(acc, u64(i64(area * 1e3)))
		}
	}

	return acc
}
