package main

g_solver: Solver

fnv1a64 :: #force_inline proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	h ~= v
	h *= 1099511628211
	return h
}

mix_solver_stats :: proc "contextless" (h_in: u64, s: ^Solver, res: SolveResult) -> u64 {
	h := fnv1a64(h_in, u64(res))
	h = fnv1a64(h, s.stats.decisions)
	h = fnv1a64(h, s.stats.propagations)
	h = fnv1a64(h, s.stats.conflicts)
	h = fnv1a64(h, s.stats.learnt_total)
	h = fnv1a64(h, s.stats.restarts)
	h = fnv1a64(h, s.stats.db_cleanups)
	h = fnv1a64(h, s.stats.theory_checks)
	h = fnv1a64(h, s.stats.theory_confls)
	h = fnv1a64(h, s.stats.simd_scans)
	h = fnv1a64(h, simd_scan_phase_digest(s))
	h = fnv1a64(h, u64(simd_rescale_and_quantize_vsids(s)))
	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037
	s := &g_solver

	// 1. Pigeonhole PHP(5, 4) -> guaranteed UNSAT
	build_php(s, 5, 4)
	r_php := solve(s, 50000)
	if r_php != .UNSAT { return 0xDEAD0001 }
	h = mix_solver_stats(h, s, r_php)

	// 2. N-Queens: 3-Queens (UNSAT) and 7-Queens (SAT, wide 7-lit clauses -> simd128 2WL)
	build_nqueens(s, 3)
	r_q3 := solve(s, 50000)
	if r_q3 != .UNSAT { return 0xDEAD0002 }
	h = mix_solver_stats(h, s, r_q3)

	build_nqueens(s, 7)
	r_q7 := solve(s, 50000)
	if r_q7 != .SAT || !verify_sat_model(s) { return 0xDEAD0003 }
	h = mix_solver_stats(h, s, r_q7)

	// 3. Graph 3-Coloring: K4 (UNSAT) and Petersen 10-node graph (SAT)
	k4_edges := [6][2]i32{
		{0, 1}, {0, 2}, {0, 3}, {1, 2}, {1, 3}, {2, 3},
	}
	build_graph_3color(s, 4, k4_edges[:])
	r_k4 := solve(s, 50000)
	if r_k4 != .UNSAT { return 0xDEAD0004 }
	h = mix_solver_stats(h, s, r_k4)

	petersen_edges := [15][2]i32{
		{0, 1}, {1, 2}, {2, 3}, {3, 4}, {4, 0},
		{5, 7}, {7, 9}, {9, 6}, {6, 8}, {8, 5},
		{0, 5}, {1, 6}, {2, 7}, {3, 8}, {4, 9},
	}
	build_graph_3color(s, 10, petersen_edges[:])
	r_pet := solve(s, 50000)
	if r_pet != .SAT || !verify_sat_model(s) { return 0xDEAD0005 }
	h = mix_solver_stats(h, s, r_pet)

	// 4. Random 3-SAT & 6-SAT instances across phase-transition seeds
	for idx in 0..<8 {
		seed := u64(0x517cc1b727220a95) + u64(idx) * 0x9e3779b97f4a7c15
		build_random_ksat(s, 42, 180, 3, seed)
		r3 := solve(s, 40000)
		if r3 == .ABORT { return 0xDEAD0010 + u64(idx) }
		if r3 == .SAT && !verify_sat_model(s) { return 0xDEAD0020 + u64(idx) }
		h = mix_solver_stats(h, s, r3)
	}

	// Wide 6-SAT stress (exercises SIMD128 replacement watch scanning)
	for idx in 0..<4 {
		seed := u64(0x243f6a8885a308d3) + u64(idx) * 0xbf58476d1ce4e5b9
		build_random_ksat(s, 36, 960, 6, seed)
		r6 := solve(s, 40000)
		if r6 == .ABORT { return 0xDEAD0030 + u64(idx) }
		if r6 == .SAT && !verify_sat_model(s) { return 0xDEAD0040 + u64(idx) }
		h = mix_solver_stats(h, s, r6)
	}

	// 5. QF_IDL Difference-Logic Scheduling (both tight UNSAT & feasible SAT)
	build_idl_jobshop(s, 6, 10, 0x123456789abcdef0) // tight makespan -> UNSAT via negative cycle lemmas
	r_idl_unsat := solve(s, 40000)
	if r_idl_unsat != .UNSAT { return 0xDEAD0050 }
	h = mix_solver_stats(h, s, r_idl_unsat)

	build_idl_jobshop(s, 6, 40, 0x123456789abcdef0) // feasible makespan -> SAT
	r_idl_sat := solve(s, 40000)
	if r_idl_sat != .SAT || !verify_sat_model(s) { return 0xDEAD0051 }
	h = mix_solver_stats(h, s, r_idl_sat)

	return h
}
