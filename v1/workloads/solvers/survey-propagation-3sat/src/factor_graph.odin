package main

MAX_VARS :: 512
MAX_CLAUSES :: 2200
MAX_EDGES :: MAX_CLAUSES * 3

Factor_Graph :: struct {
	n_vars:    i32,
	n_clauses: i32,

	// Original immutable 3-SAT formula
	orig_var:  [MAX_CLAUSES][3]i32,
	orig_sign: [MAX_CLAUSES][3]i8, // +1 or -1

	// Active clause state (under partial assignment)
	clause_sat: [MAX_CLAUSES]bool,
	clause_len: [MAX_CLAUSES]i32,

	// Variable assignment: 0 = unassigned, +1 = true, -1 = false
	var_val:   [MAX_VARS]i8,
	var_fixed: [MAX_VARS]bool,

	// Occurrence lists (CSR-like linked lists over edges 0 ..< 3*n_clauses)
	var_head:  [MAX_VARS]i32,
	edge_next: [MAX_EDGES]i32,
	edge_cl:   [MAX_EDGES]i32,
	edge_var:  [MAX_EDGES]i32,
	edge_sign: [MAX_EDGES]i8,
	edge_slot: [MAX_EDGES]i8,

	// Survey Propagation cavity arrays per edge
	eta:       [MAX_EDGES]f64,
}

g_fg: Factor_Graph

Rng :: struct {
	s: u64,
}

rng_next :: proc "contextless" (r: ^Rng) -> u64 {
	r.s += 0x9e3779b97f4a7c15
	z := r.s
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

rng_f64 :: proc "contextless" (r: ^Rng) -> f64 {
	return f64(rng_next(r) >> 11) * (1.0 / 9007199254740992.0)
}

rng_intn :: proc "contextless" (r: ^Rng, n: i32) -> i32 {
	if n <= 1 do return 0
	return i32(rng_next(r) % u64(n))
}

fg_reset_state :: proc "contextless" (fg: ^Factor_Graph, seed: u64) {
	rng := Rng{s = seed}
	for v: i32 = 0; v < fg.n_vars; v += 1 {
		fg.var_val[v] = 0
		fg.var_fixed[v] = false
	}
	for c: i32 = 0; c < fg.n_clauses; c += 1 {
		fg.clause_sat[c] = false
		fg.clause_len[c] = 3
		for k: i32 = 0; k < 3; k += 1 {
			e := c * 3 + k
			fg.eta[e] = 0.05 + 0.80 * rng_f64(&rng)
		}
	}
}

fg_build_occurrences :: proc "contextless" (fg: ^Factor_Graph) {
	for v: i32 = 0; v < fg.n_vars; v += 1 {
		fg.var_head[v] = -1
	}
	for c: i32 = 0; c < fg.n_clauses; c += 1 {
		for k: i32 = 0; k < 3; k += 1 {
			e := c * 3 + k
			v := fg.orig_var[c][k]
			fg.edge_cl[e] = c
			fg.edge_var[e] = v
			fg.edge_sign[e] = fg.orig_sign[c][k]
			fg.edge_slot[e] = i8(k)
			fg.edge_next[e] = fg.var_head[v]
			fg.var_head[v] = e
		}
	}
}

// Assigns variable `v` to `val` (+1 or -1) and performs iterative unit propagation.
// Returns false if a clause becomes falsified (conflict).
fg_assign_and_propagate :: proc "contextless" (fg: ^Factor_Graph, v_in: i32, val_in: i8) -> bool {
	queue_var: [MAX_VARS]i32
	queue_val: [MAX_VARS]i8
	q_head: i32 = 0
	q_tail: i32 = 0

	queue_var[q_tail] = v_in
	queue_val[q_tail] = val_in
	q_tail += 1

	for q_head < q_tail {
		v := queue_var[q_head]
		val := queue_val[q_head]
		q_head += 1

		if fg.var_fixed[v] {
			if fg.var_val[v] != val do return false
			continue
		}
		fg.var_fixed[v] = true
		fg.var_val[v] = val

		e := fg.var_head[v]
		for e >= 0 {
			c := fg.edge_cl[e]
			if !fg.clause_sat[c] {
				if fg.edge_sign[e] == val {
					fg.clause_sat[c] = true
				} else {
					fg.clause_len[c] -= 1
					if fg.clause_len[c] <= 0 {
						return false
					}
					if fg.clause_len[c] == 1 {
						// Find remaining unassigned literal in clause c
						unit_v: i32 = -1
						unit_s: i8 = 0
						already_sat := false
						for k: i32 = 0; k < 3; k += 1 {
							lv := fg.orig_var[c][k]
							ls := fg.orig_sign[c][k]
							if fg.var_fixed[lv] {
								if fg.var_val[lv] == ls {
									already_sat = true
									break
								}
							} else {
								unit_v = lv
								unit_s = ls
							}
						}
						if !already_sat {
							if unit_v < 0 do return false
							queue_var[q_tail] = unit_v
							queue_val[q_tail] = unit_s
							q_tail += 1
						} else {
							fg.clause_sat[c] = true
						}
					}
				}
			}
			e = fg.edge_next[e]
		}
	}
	return true
}

verify_sat_assignment :: proc "contextless" (fg: ^Factor_Graph, assign: ^[MAX_VARS]i8) -> bool {
	for c: i32 = 0; c < fg.n_clauses; c += 1 {
		sat := false
		for k: i32 = 0; k < 3; k += 1 {
			v := fg.orig_var[c][k]
			s := fg.orig_sign[c][k]
			if assign[v] == s {
				sat = true
				break
			}
		}
		if !sat do return false
	}
	return true
}
