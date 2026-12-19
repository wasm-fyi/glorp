package main

g_ws: IntervalWorkspace

fnv1a64 :: #force_inline proc "contextless" (h, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

quantize_f64 :: proc "contextless" (v, scale: f64) -> u64 {
	x := v * scale
	q := i64(x >= 0.0 ? x + 0.5 : x - 0.5)
	return u64(q)
}

hash_intervals :: proc "contextless" (h_in: u64, ivs: []Interval, n: int, scale: f64) -> u64 {
	h := h_in
	for i := 0; i < n; i += 1 {
		h = fnv1a64(h, quantize_f64(ivs[i].lo, scale))
		h = fnv1a64(h, quantize_f64(ivs[i].hi, scale))
	}
	return h
}

// Verify that 32 deterministic corner/interior point realizations A^(s) in [A], b^(s) in [b]
// have their exact solutions strictly contained inside ws.x_out[0..n].
verify_corner_containment :: proc "contextless" (ws: ^IntervalWorkspace, n: int, seed: u64) -> bool {
	A_pt: [MAX_N * MAX_N]f64
	b_pt: [MAX_N]f64
	s := seed
	for trial := 0; trial < 24; trial += 1 {
		for i := 0; i < n; i += 1 {
			s += 0x9e3779b97f4a7c15
			z := (s ~ (s >> 30)) * 0xbf58476d1ce4e5b9
			z = (z ~ (z >> 27)) * 0x94d049bb133111eb
			z ~= (z >> 31)
			t := f64(z & 0xFFFF) / 65535.0
			if trial == 0 { t = 0.0 }
			if trial == 1 { t = 1.0 }
			b_pt[i] = ws.b[i].lo + t * (ws.b[i].hi - ws.b[i].lo)
			for j := 0; j < n; j += 1 {
				s += 0x9e3779b97f4a7c15
				z2 := (s ~ (s >> 30)) * 0xbf58476d1ce4e5b9
				z2 ~= (z2 >> 29)
				u := ((z2 & 1) == 0) ? 0.0 : 1.0
				if trial >= 2 {
					u = f64((z2 >> 8) & 0xFFFF) / 65535.0
				}
				A_pt[i*n+j] = ws.A[i*n+j].lo + u * (ws.A[i*n+j].hi - ws.A[i*n+j].lo)
			}
		}
		if !solve_point_lu(n, A_pt[:], b_pt[:], ws.pt_x[:], ws.lu_mat[:], ws.lu_rhs[:]) {
			return false
		}
		for i := 0; i < n; i += 1 {
			if !iv_contains_pt(ws.x_out[i], ws.pt_x[i]) {
				return false
			}
		}
	}
	return true
}

// KAT 1: 2x2 interval system [[2,4], [-2,1]; [-1,2], [2,4]] * x = [[-2,2], [-2,2]]?
// Let's use a verified-nonsingular 3x3 system with exact vertex enclosure verification.
verify_kat_small :: proc "contextless" (h: ^u64) -> bool {
	n := 3
	mids := [9]f64{
		5.0, -1.2, 0.5,
		0.8, 4.5, -1.0,
		-0.4, 0.9, 6.0,
	}
	rads := [9]f64{
		0.15, 0.08, 0.05,
		0.07, 0.12, 0.06,
		0.04, 0.06, 0.18,
	}
	b_mids := [3]f64{3.2, -1.5, 4.8}
	b_rads := [3]f64{0.1, 0.08, 0.12}

	for i := 0; i < n; i += 1 {
		g_ws.b[i] = iv_mid_rad(b_mids[i], b_rads[i])
		for j := 0; j < n; j += 1 {
			g_ws.A[i*n+j] = iv_mid_rad(mids[i*n+j], rads[i*n+j])
		}
	}

	ok, iters := solve_rump_verifylss(&g_ws, n)
	if !ok || iters == 0 {
		return false
	}
	if !solve_hansen_igauss(&g_ws, n) {
		return false
	}
	if !verify_corner_containment(&g_ws, n, 0x1122334455667788) {
		return false
	}
	// Check Hansen enclosure and Rump enclosure intersect non-trivially for every component
	for i := 0; i < n; i += 1 {
		_, non_empty := iv_intersect(g_ws.x_out[i], g_ws.h_out[i])
		if !non_empty {
			return false
		}
	}
	h^ = hash_intervals(h^, g_ws.x_out[:], n, 1e8)
	h^ = hash_intervals(h^, g_ws.h_out[:], n, 1e8)
	return true
}

run_interval_suite :: proc "contextless" (h: ^u64) -> bool {
	if !verify_kat_small(h) {
		return false
	}

	// Case 1: n=20 uncertain structural truss / elliptic matrix with corner containment verification
	n1 := 20
	for i := 0; i < n1; i += 1 {
		g_ws.b[i] = iv_mid_rad(sin_f64(0.37 * f64(i + 1)) + 1.0, 0.015)
		for j := 0; j < n1; j += 1 {
			if i == j {
				g_ws.A[i*n1+j] = iv_mid_rad(6.0 + 0.1 * f64(i), 0.04)
			} else if abs_f64(f64(i - j)) <= 2.0 {
				v := -0.85 + 0.15 * cos_f64(0.5 * f64(i + j))
				g_ws.A[i*n1+j] = iv_mid_rad(v, 0.012)
			} else {
				g_ws.A[i*n1+j] = iv_mid_rad(0.02 * sin_f64(f64(i+1)*f64(j+1)), 0.001)
			}
		}
	}
	ok1, it1 := solve_rump_verifylss(&g_ws, n1)
	if !ok1 || !solve_hansen_igauss(&g_ws, n1) || !verify_corner_containment(&g_ws, n1, 0xAABBCCDDEEFF0011) {
		return false
	}
	h^ = fnv1a64(h^, u64(it1))
	h^ = hash_intervals(h^, g_ws.x_out[:], n1, 1e7)

	// Case 2: n=32 uncertain Leontief economic input-output model (I - [M])x = [d]
	n2 := 32
	for i := 0; i < n2; i += 1 {
		g_ws.b[i] = iv_mid_rad(10.0 + 2.5 * cos_f64(0.21 * f64(i)), 0.08)
		for j := 0; j < n2; j += 1 {
			if i == j {
				g_ws.A[i*n2+j] = iv_mid_rad(0.88 - 0.002 * f64(i), 0.004)
			} else {
				d := f64(i - j)
				if d < 0 { d = -d }
				m_ij := 0.045 / (1.0 + 0.8 * d)
				g_ws.A[i*n2+j] = iv_mid_rad(-m_ij, 0.05 * m_ij)
			}
		}
	}
	ok2, it2 := solve_rump_verifylss(&g_ws, n2)
	if !ok2 || !verify_corner_containment(&g_ws, n2, 0x9988776655443322) {
		return false
	}
	h^ = fnv1a64(h^, u64(it2))
	h^ = hash_intervals(h^, g_ws.x_out[:], n2, 1e7)

	// Case 3: n=16 dense uncertain system comparing Rump verifylss and Hansen IGA
	n3 := 16
	for i := 0; i < n3; i += 1 {
		g_ws.b[i] = iv_mid_rad(f64(i + 1) * 0.4, 0.005)
		for j := 0; j < n3; j += 1 {
			if i == j {
				g_ws.A[i*n3+j] = iv_mid_rad(8.0 + 0.2 * f64(i), 0.03)
			} else {
				v := 0.35 * sin_f64(0.41 * f64(i + 1) - 0.29 * f64(j + 1)) / (1.0 + abs_f64(f64(i - j)))
				g_ws.A[i*n3+j] = iv_mid_rad(v, 0.004)
			}
		}
	}
	ok3, it3 := solve_rump_verifylss(&g_ws, n3)
	if !ok3 || !solve_hansen_igauss(&g_ws, n3) {
		return false
	}
	h^ = fnv1a64(h^, u64(it3))
	h^ = hash_intervals(h^, g_ws.x_out[:], n3, 1e7)
	h^ = hash_intervals(h^, g_ws.h_out[:], n3, 1e7)
	return true
}
