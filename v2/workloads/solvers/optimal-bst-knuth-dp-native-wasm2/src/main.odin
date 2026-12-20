package main

g_ws: ObstWorkspace

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

verify_kats :: proc "contextless" (h: ^u64) -> bool {
	// 1. CLRS Table 15.1 example: exact cost = 2.75, root[1][5] = 2
	p_clrs := [6]f64{0.0, 0.15, 0.10, 0.05, 0.10, 0.20}
	q_clrs := [6]f64{0.05, 0.10, 0.05, 0.05, 0.05, 0.10}
	for i in 0 ..= 5 {
		g_ws.p[i] = p_clrs[i]
		g_ws.q[i] = q_clrs[i]
	}
	c_knuth := solve_obst_knuth(&g_ws, 5)
	if abs_f64(c_knuth - 2.75) > 1e-12 || g_ws.root[1][5] != 2 {
		return false
	}
	var_cost := 0.0
	max_d := 0
	th: u64 = 14695981039346656037
	if !walk_and_verify(&g_ws, 1, 5, 0, &var_cost, &max_d, &th) {
		return false
	}
	if abs_f64(var_cost - c_knuth) > 1e-12 {
		return false
	}
	c_cubic := solve_obst_cubic(&g_ws, 5)
	if abs_f64(c_cubic - c_knuth) > 1e-12 {
		return false
	}
	h^ = fnv64(h^, u64(i64(c_knuth * 1.0e9)))
	h^ = fnv64(h^, th)

	// 2. Uniform 31-key tree (q = 0, p = 1/31) -> perfect balanced binary tree
	// Sum_{d=0..4} 2^d * (d+1) / 31 = (1 + 4 + 12 + 32 + 80) / 31 = 129 / 31
	for i in 0 ..= 31 {
		g_ws.p[i] = i == 0 ? 0.0 : 1.0 / 31.0
		g_ws.q[i] = 0.0
	}
	c_uni := solve_obst_knuth(&g_ws, 31)
	if abs_f64(c_uni - 129.0 / 31.0) > 1e-11 || g_ws.root[1][31] != 16 {
		return false
	}
	h^ = fnv64(h^, u64(i64(c_uni * 1.0e9)))

	// 3. Cross-check O(n^2) Knuth vs O(n^3) cubic on skewed Zipf n = 40
	sum_w := 0.0
	for i in 1 ..= 40 {
		g_ws.p[i] = 1.0 / f64(i)
		sum_w += g_ws.p[i]
	}
	for i in 0 ..= 40 {
		g_ws.q[i] = 0.25 / f64(i + 2)
		sum_w += g_ws.q[i]
	}
	for i in 1 ..= 40 { g_ws.p[i] /= sum_w }
	for i in 0 ..= 40 { g_ws.q[i] /= sum_w }

	c_k40 := solve_obst_knuth(&g_ws, 40)
	c_c40 := solve_obst_cubic(&g_ws, 40)
	if abs_f64(c_k40 - c_c40) > 1e-11 {
		return false
	}
	h^ = fnv64(h^, u64(i64(c_k40 * 1.0e9)))
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037
	if !verify_kats(&h) {
		return 0xDEAD0001
	}

	rng: u64 = 0x517cc1b727220a95
	for round in 0 ..< 18 {
		n := 24 + (round % 7) * 16
		if n > MAX_KEYS { n = MAX_KEYS }

		mode := round % 4
		total := 0.0
		g_ws.p[0] = 0.0
		for i in 1 ..= n {
			w: f64
			switch mode {
			case 0: // Random positive weights
				w = f64(10 + (splitmix64(&rng) % 500))
			case 1: // Zipf-like skewed weights shuffled deterministically
				rank := ((i * 37 + round * 13) % n) + 1
				w = 1000.0 / f64(rank)
			case 2: // Bimodal peaks
				d1 := i - n / 3
				d2 := i - (2 * n) / 3
				w = 20.0 + 400.0 / f64(1 + d1 * d1) + 350.0 / f64(1 + d2 * d2)
			case: // Geometric / exponential ramp
				w = f64(1 + ((i * i) % 197))
			}
			g_ws.p[i] = w
			total += w
		}
		for i in 0 ..= n {
			qw := f64(2 + (splitmix64(&rng) % 80))
			g_ws.q[i] = qw
			total += qw
		}
		for i in 1 ..= n { g_ws.p[i] /= total }
		for i in 0 ..= n { g_ws.q[i] /= total }

		cost := solve_obst_knuth(&g_ws, n)
		walk_cost := 0.0
		max_d := 0
		th: u64 = 14695981039346656037
		if !walk_and_verify(&g_ws, 1, n, 0, &walk_cost, &max_d, &th) {
			return 0xDEAD0002
		}
		if abs_f64(walk_cost - cost) > 1e-10 {
			return 0xDEAD0003
		}

		h = fnv64(h, u64(i64(cost * 1.0e8)))
		h = fnv64(h, u64(g_ws.root[1][n]))
		h = fnv64(h, u64(max_d))
		h = fnv64(h, th)
	}

	return h
}
