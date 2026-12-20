package main

g_csp: CSP
g_sol: [MAX_VARS]i32

fnv64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 0x100000001b3
}

build_n_queens :: proc "contextless" (csp: ^CSP, n: int) {
	csp_init(csp, n, n)
	for i in 0 ..< n {
		for j in i + 1 ..< n {
			csp_add_constr(csp, i, j, .NEQ)
			csp_add_constr(csp, i, j, .DIAG_NEQ, j - i)
		}
	}
}

build_petersen_csp :: proc "contextless" (csp: ^CSP, k_colors: int) {
	csp_init(csp, 10, k_colors)
	for i in 0 ..< 5 {
		csp_add_constr(csp, i, (i + 1) % 5, .NEQ)
		csp_add_constr(csp, i, i + 5, .NEQ)
		csp_add_constr(csp, i + 5, ((i + 2) % 5) + 5, .NEQ)
	}
}

build_mycielski_m4_csp :: proc "contextless" (csp: ^CSP, k_colors: int) {
	// 11 vertices, chi = 4
	csp_init(csp, 11, k_colors)
	for i in 0 ..< 5 {
		u := i
		v := (i + 1) % 5
		csp_add_constr(csp, u, v, .NEQ)
		csp_add_constr(csp, u, 5 + v, .NEQ)
		csp_add_constr(csp, 5 + u, v, .NEQ)
	}
	for u in 0 ..< 5 {
		csp_add_constr(csp, 5 + u, 10, .NEQ)
	}
}

build_freq_assignment :: proc "contextless" (csp: ^CSP, n_nodes, n_channels: int, seed: u64) {
	csp_init(csp, n_nodes, n_channels)
	rng := seed
	for i in 0 ..< n_nodes {
		for j in i + 1 ..< n_nodes {
			rng = rng * 6364136223846793005 + 1442695040888963407
			r := (rng >> 32) % 100
			if r < 14 {
				csp_add_constr(csp, i, j, .ABS_GE, 3)
			} else if r < 34 {
				csp_add_constr(csp, i, j, .ABS_GE, 2)
			} else if r < 52 {
				csp_add_constr(csp, i, j, .NEQ)
			}
		}
	}
}

build_latin_square :: proc "contextless" (csp: ^CSP, side: int, seed: u64) {
	n := side * side
	csp_init(csp, n, side)
	for r in 0 ..< side {
		for c1 in 0 ..< side {
			for c2 in c1 + 1 ..< side {
				csp_add_constr(csp, r * side + c1, r * side + c2, .NEQ)
				csp_add_constr(csp, c1 * side + r, c2 * side + r, .NEQ)
			}
		}
	}
	// Fix a valid cyclic Latin diagonal + sparse clues so completion is unique/constrained
	rng := seed
	for r in 0 ..< side {
		for c in 0 ..< side {
			rng = rng * 6364136223846793005 + 1442695040888963407
			if (r == c && r < side - 1) || ((rng >> 40) % 100) < 18 {
				val := (r + c) % side
				csp.dom[r * side + c] = u64(1) << uint(val)
			}
		}
	}
}

verify_kats :: proc "contextless" (h: ^u64) -> bool {
	// 1. 8-Queens SAT
	build_n_queens(&g_csp, 8)
	if !mac_solve(&g_csp, 5000, g_sol[:]) || !csp_verify_solution(&g_csp, g_sol[:]) {
		return false
	}
	h^ = fnv64(h^, g_csp.nodes)

	// 2. K5 4-coloring UNSAT (must prove UNSAT with wipeouts & wdeg weight increments)
	csp_init(&g_csp, 5, 4)
	for i in 0 ..< 5 {
		for j in i + 1 ..< 5 {
			csp_add_constr(&g_csp, i, j, .NEQ)
		}
	}
	if mac_solve(&g_csp, 5000, g_sol[:]) || g_csp.wipeouts == 0 {
		return false
	}
	h^ = fnv64(h^, g_csp.wipeouts)

	// 3. Mycielski M4: 3-coloring UNSAT, 4-coloring SAT
	build_mycielski_m4_csp(&g_csp, 3)
	if mac_solve(&g_csp, 10000, g_sol[:]) {
		return false
	}
	h^ = fnv64(h^, g_csp.nodes)
	h^ = fnv64(h^, g_csp.wipeouts)

	build_mycielski_m4_csp(&g_csp, 4)
	if !mac_solve(&g_csp, 10000, g_sol[:]) || !csp_verify_solution(&g_csp, g_sol[:]) {
		return false
	}
	h^ = fnv64(h^, g_csp.nodes)
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037
	if !verify_kats(&h) {
		return 0xDEAD0001
	}

	// 1. N-Queens for N in 10, 12, 16, 20, 24
	queen_sizes := [5]int{10, 12, 16, 20, 24}
	for n in queen_sizes {
		build_n_queens(&g_csp, n)
		if !mac_solve(&g_csp, 20000, g_sol[:]) || !csp_verify_solution(&g_csp, g_sol[:]) {
			return 0xDEAD0002
		}
		h = fnv64(h, g_csp.nodes)
		for i in 0 ..< n {
			h = fnv64(h, u64(g_sol[i]))
		}
	}

	// 2. Petersen 3-coloring + Queen 5x5 5-coloring
	build_petersen_csp(&g_csp, 3)
	if !mac_solve(&g_csp, 5000, g_sol[:]) || !csp_verify_solution(&g_csp, g_sol[:]) {
		return 0xDEAD0003
	}
	h = fnv64(h, g_csp.nodes)

	// 3. Frequency assignment / Radio-link CSPs (both tight UNSAT & feasible SAT)
	freq_configs := [4][3]int{
		{16, 9, 101},
		{18, 12, 202},
		{20, 8, 303},
		{22, 14, 404},
	}
	for cfg in freq_configs {
		build_freq_assignment(&g_csp, cfg[0], cfg[1], u64(cfg[2]) * 0x9e3779b97f4a7c15)
		sat := mac_solve(&g_csp, 15000, g_sol[:])
		if sat && !csp_verify_solution(&g_csp, g_sol[:]) {
			return 0xDEAD0004
		}
		h = fnv64(h, u64(sat ? 1 : 0))
		h = fnv64(h, g_csp.nodes)
		h = fnv64(h, g_csp.wipeouts)
		h = fnv64(h, g_csp.pruned_ng)
		if sat {
			for i in 0 ..< cfg[0] {
				h = fnv64(h, u64(g_sol[i]))
			}
		}
		for c in 0 ..< g_csp.n_constrs {
			h = fnv64(h, u64(g_csp.constrs[c].weight))
		}
	}

	// 4. Latin square completions (6x6, 7x7, 8x8)
	for side in 6 ..= 8 {
		build_latin_square(&g_csp, side, u64(side) * 0x517cc1b727220a95)
		sat := mac_solve(&g_csp, 20000, g_sol[:])
		if !sat || !csp_verify_solution(&g_csp, g_sol[:]) {
			return 0xDEAD0005
		}
		h = fnv64(h, g_csp.nodes)
		for i in 0 ..< side * side {
			h = fnv64(h, u64(g_sol[i]))
		}
	}

	return h
}
