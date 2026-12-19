package main

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

verify_sat_model :: proc "contextless" (s: ^Solver) -> bool {
	for v: i32 = 0; v < s.num_vars; v += 1 {
		if s.assigns[v] == VAL_UNASSIGNED {
			return false
		}
	}
	for i: i32 = 0; i < s.orig_clauses; i += 1 {
		c := &s.clauses[i]
		if c.dead { continue }
		sat := false
		for j: i32 = 0; j < c.size; j += 1 {
			if lit_val(s, s.lit_pool[c.offset + j]) == VAL_TRUE {
				sat = true
				break
			}
		}
		if !sat { return false }
	}
	if s.has_theory {
		if theory_check_consistency(s) != CREF_NONE {
			return false
		}
	}
	return true
}

// Pigeonhole Principle PHP(pigeons, holes): pigeons = holes + 1 -> UNSAT
build_php :: proc "contextless" (s: ^Solver, pigeons, holes: i32) {
	solver_init(s, pigeons * holes)
	row: [16]i32
	for p: i32 = 0; p < pigeons; p += 1 {
		for h: i32 = 0; h < holes; h += 1 {
			row[h] = mk_lit(p * holes + h, 0)
		}
		add_clause(s, row[:holes])
	}
	pair: [2]i32
	for h: i32 = 0; h < holes; h += 1 {
		for p1: i32 = 0; p1 < pigeons; p1 += 1 {
			for p2 := p1 + 1; p2 < pigeons; p2 += 1 {
				pair[0] = mk_lit(p1 * holes + h, 1)
				pair[1] = mk_lit(p2 * holes + h, 1)
				add_clause(s, pair[:])
			}
		}
	}
}

// N-Queens SAT/UNSAT problem (exercises wide >= 6-lit clauses -> simd128 scanner)
build_nqueens :: proc "contextless" (s: ^Solver, n: i32) {
	solver_init(s, n * n)
	row: [16]i32
	// At least one queen per row
	for r: i32 = 0; r < n; r += 1 {
		for c: i32 = 0; c < n; c += 1 {
			row[c] = mk_lit(r * n + c, 0)
		}
		add_clause(s, row[:n])
	}
	pair: [2]i32
	// At most one per row and column
	for i: i32 = 0; i < n; i += 1 {
		for a: i32 = 0; a < n; a += 1 {
			for b := a + 1; b < n; b += 1 {
				pair[0] = mk_lit(i * n + a, 1)
				pair[1] = mk_lit(i * n + b, 1)
				add_clause(s, pair[:])

				pair[0] = mk_lit(a * n + i, 1)
				pair[1] = mk_lit(b * n + i, 1)
				add_clause(s, pair[:])
			}
		}
	}
	// Diagonals
	for r1: i32 = 0; r1 < n; r1 += 1 {
		for c1: i32 = 0; c1 < n; c1 += 1 {
			for r2 := r1 + 1; r2 < n; r2 += 1 {
				dr := r2 - r1
				if c1 + dr < n {
					pair[0] = mk_lit(r1 * n + c1, 1)
					pair[1] = mk_lit(r2 * n + (c1 + dr), 1)
					add_clause(s, pair[:])
				}
				if c1 - dr >= 0 {
					pair[0] = mk_lit(r1 * n + c1, 1)
					pair[1] = mk_lit(r2 * n + (c1 - dr), 1)
					add_clause(s, pair[:])
				}
			}
		}
	}
}

// Random k-SAT near phase transition (also mixes 6-lit clauses to stress SIMD 2WL scanner)
build_random_ksat :: proc "contextless" (s: ^Solver, num_vars, num_clauses, k: i32, seed: u64) {
	solver_init(s, num_vars)
	rng := seed
	cl: [16]i32
	for _ in 0..<num_clauses {
		for j: i32 = 0; j < k; j += 1 {
			v := i32(splitmix64(&rng) % u64(num_vars))
			// Avoid duplicate vars inside the same clause
			for {
				dup := false
				for p: i32 = 0; p < j; p += 1 {
					if lit_var(cl[p]) == v {
						dup = true
						break
					}
				}
				if !dup { break }
				v = (v + 1) % num_vars
			}
			sign := i32(splitmix64(&rng) & 1)
			cl[j] = mk_lit(v, sign)
		}
		add_clause(s, cl[:k])
	}
}

// Graph 3-Coloring
build_graph_3color :: proc "contextless" (s: ^Solver, num_nodes: i32, edges: [][2]i32) {
	solver_init(s, num_nodes * 3)
	tri: [3]i32
	pair: [2]i32
	for u: i32 = 0; u < num_nodes; u += 1 {
		tri[0] = mk_lit(u * 3 + 0, 0)
		tri[1] = mk_lit(u * 3 + 1, 0)
		tri[2] = mk_lit(u * 3 + 2, 0)
		add_clause(s, tri[:])
		for c1: i32 = 0; c1 < 3; c1 += 1 {
			for c2 := c1 + 1; c2 < 3; c2 += 1 {
				pair[0] = mk_lit(u * 3 + c1, 1)
				pair[1] = mk_lit(u * 3 + c2, 1)
				add_clause(s, pair[:])
			}
		}
	}
	for e in edges {
		u := e[0]
		v := e[1]
		for c: i32 = 0; c < 3; c += 1 {
			pair[0] = mk_lit(u * 3 + c, 1)
			pair[1] = mk_lit(v * 3 + c, 1)
			add_clause(s, pair[:])
		}
	}
}

// QF_IDL Job-Shop Difference-Logic SMT instance:
// Tasks 1..N have start times t_i relative to origin t_0 = 0.
// Deadline makespan D: t_i - t_0 <= D - dur_i and t_0 - t_i <= 0.
// Disjunctive machine conflicts: (t_i - t_j <= -dur_i) \/ (t_j - t_i <= -dur_j).
build_idl_jobshop :: proc "contextless" (s: ^Solver, num_jobs: i32, makespan: i32, seed: u64) {
	// Variables:
	// 0 .. num_jobs-1: lower bound (t_0 - t_i <= 0) forced true
	// num_jobs .. 2*num_jobs-1: upper bound (t_i - t_0 <= makespan - dur_i) forced true
	// remaining: pairs (i < j) -> 2 mutex literals (i before j, j before i)
	num_pairs := (num_jobs * (num_jobs - 1)) / 2
	total_vars := num_jobs * 2 + num_pairs * 2
	solver_init(s, total_vars)

	rng := seed
	dur: [16]i32
	for i: i32 = 0; i < num_jobs; i += 1 {
		dur[i] = 2 + i32(splitmix64(&rng) % 5)
		// Force 0 <= t_i <= makespan - dur[i]
		l_lb := mk_lit(i, 0)
		l_ub := mk_lit(num_jobs + i, 0)
		theory_add_edge(s, 0, i16(i + 1), 0, l_lb)
		theory_add_edge(s, i16(i + 1), 0, makespan - dur[i], l_ub)
		u1 := [1]i32{l_lb}
		u2 := [1]i32{l_ub}
		add_clause(s, u1[:])
		add_clause(s, u2[:])
	}

	v_idx := num_jobs * 2
	for i: i32 = 0; i < num_jobs; i += 1 {
		for j := i + 1; j < num_jobs; j += 1 {
			l_ij := mk_lit(v_idx, 0)
			l_ji := mk_lit(v_idx + 1, 0)
			v_idx += 2
			// t_i + dur[i] <= t_j  <=>  t_i - t_j <= -dur[i]
			theory_add_edge(s, i16(i + 1), i16(j + 1), -dur[i], l_ij)
			// t_j + dur[j] <= t_i  <=>  t_j - t_i <= -dur[j]
			theory_add_edge(s, i16(j + 1), i16(i + 1), -dur[j], l_ji)
			// Disjunction: one must hold
			disj := [2]i32{l_ij, l_ji}
			add_clause(s, disj[:])
			// Optional precedence hint on subset of pairs
			if (i + j) % 3 == 0 && i + 2 < num_jobs {
				// Precedence chain constraint
				hint := [2]i32{l_ij, mk_lit(num_jobs + j, 0)}
				add_clause(s, hint[:])
			}
		}
	}
}
