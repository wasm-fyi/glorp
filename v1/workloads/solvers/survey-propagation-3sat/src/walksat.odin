package main

Walksat_Result :: struct {
	solved: bool,
	flips:  u64,
	assign: [MAX_VARS]i8,
}

g_ws_sat_cnt: [MAX_CLAUSES]i32
g_ws_unsat: [MAX_CLAUSES]i32
g_ws_unsat_pos: [MAX_CLAUSES]i32

// Runs focused WalkSAT on the residual (or full) formula while respecting fixed SP variables.
walksat_solve :: proc "contextless" (fg: ^Factor_Graph, max_flips: u64, seed: u64, respect_fixed: bool) -> Walksat_Result {
	res: Walksat_Result
	rng := Rng{s = seed}

	for v: i32 = 0; v < fg.n_vars; v += 1 {
		if respect_fixed && fg.var_fixed[v] {
			res.assign[v] = fg.var_val[v]
		} else {
			res.assign[v] = (rng_next(&rng) & 1) == 0 ? 1 : -1
		}
	}

	num_unsat: i32 = 0
	for c: i32 = 0; c < fg.n_clauses; c += 1 {
		sc: i32 = 0
		for k: i32 = 0; k < 3; k += 1 {
			if res.assign[fg.orig_var[c][k]] == fg.orig_sign[c][k] {
				sc += 1
			}
		}
		g_ws_sat_cnt[c] = sc
		if sc == 0 {
			g_ws_unsat_pos[c] = num_unsat
			g_ws_unsat[num_unsat] = c
			num_unsat += 1
		} else {
			g_ws_unsat_pos[c] = -1
		}
	}

	for flip: u64 = 0; flip < max_flips; flip += 1 {
		if num_unsat == 0 {
			res.solved = true
			res.flips = flip
			return res
		}

		c := g_ws_unsat[rng_intn(&rng, num_unsat)]

		// Evaluate break count for each unfixed literal in clause c
		cands: [3]i32
		breaks: [3]i32
		n_cands: i32 = 0
		min_break: i32 = 1 << 20
		best_v: i32 = -1

		for k: i32 = 0; k < 3; k += 1 {
			v := fg.orig_var[c][k]
			if respect_fixed && fg.var_fixed[v] do continue

			brk: i32 = 0
			cur_val := res.assign[v]
			e := fg.var_head[v]
			for e >= 0 {
				cl := fg.edge_cl[e]
				if fg.edge_sign[e] == cur_val && g_ws_sat_cnt[cl] == 1 {
					brk += 1
				}
				e = fg.edge_next[e]
			}
			cands[n_cands] = v
			breaks[n_cands] = brk
			if brk < min_break {
				min_break = brk
				best_v = v
			}
			n_cands += 1
		}

		if n_cands == 0 {
			// Conflict inside fixed variables
			res.flips = flip
			return res
		}

		chosen := best_v
		if min_break > 0 {
			// With probability ~0.40 pick random candidate in clause, else min-break
			if (rng_next(&rng) % 100) < 40 {
				chosen = cands[rng_intn(&rng, n_cands)]
			}
		}

		// Flip chosen variable and update unsat list incrementally
		old_val := res.assign[chosen]
		new_val := -old_val
		res.assign[chosen] = new_val

		e := fg.var_head[chosen]
		for e >= 0 {
			cl := fg.edge_cl[e]
			if fg.edge_sign[e] == new_val {
				g_ws_sat_cnt[cl] += 1
				if g_ws_sat_cnt[cl] == 1 && g_ws_unsat_pos[cl] >= 0 {
					pos := g_ws_unsat_pos[cl]
					last := g_ws_unsat[num_unsat - 1]
					g_ws_unsat[pos] = last
					g_ws_unsat_pos[last] = pos
					g_ws_unsat_pos[cl] = -1
					num_unsat -= 1
				}
			} else {
				g_ws_sat_cnt[cl] -= 1
				if g_ws_sat_cnt[cl] == 0 && g_ws_unsat_pos[cl] < 0 {
					g_ws_unsat_pos[cl] = num_unsat
					g_ws_unsat[num_unsat] = cl
					num_unsat += 1
				}
			}
			e = fg.edge_next[e]
		}
	}

	res.solved = (num_unsat == 0)
	res.flips = max_flips
	return res
}
