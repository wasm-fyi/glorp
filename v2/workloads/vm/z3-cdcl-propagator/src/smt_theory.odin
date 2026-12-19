package main

// Difference-Logic (QF_IDL) theory propagator:
// Checks active edges (x_u - x_v <= weight) implied by the current Boolean trail.
// Uses Bellman-Ford negative-cycle detection and synthesizes a minimal theory
// conflict clause (~l_1 \/ ~l_2 \/ ... \/ ~l_k) when a negative cycle is detected.

theory_add_edge :: proc "contextless" (s: ^Solver, u, v: i16, weight: i32, lit: i32) {
	if s.idl_edges_len >= MAX_IDL_EDGES {
		return
	}
	idx := s.idl_edges_len
	s.idl_edges_len += 1
	s.idl_edges[idx] = IdlEdge{
		u      = u,
		v      = v,
		weight = weight,
		lit    = lit,
		active = false,
	}
	s.has_theory = true
	if int(u) + 1 > int(s.idl_nodes) { s.idl_nodes = i32(u) + 1 }
	if int(v) + 1 > int(s.idl_nodes) { s.idl_nodes = i32(v) + 1 }
	vr := lit_var(lit)
	if vr >= 0 && vr < MAX_VARS {
		s.var_to_edge[vr] = idx
	}
}

theory_check_consistency :: proc "contextless" (s: ^Solver) -> i32 {
	if !s.has_theory || s.idl_nodes <= 0 || s.idl_edges_len <= 0 {
		return CREF_NONE
	}
	s.stats.theory_checks += 1

	n := s.idl_nodes
	if n > MAX_IDL_NODES { n = MAX_IDL_NODES }

	dist: [MAX_IDL_NODES]i32
	pred_edge: [MAX_IDL_NODES]i32
	for i in 0..<n {
		dist[i] = 0
		pred_edge[i] = -1
	}

	// Collect active edges from current trail assignment
	active_count: i32 = 0
	active_idx: [MAX_IDL_EDGES]i32
	for ei: i32 = 0; ei < s.idl_edges_len; ei += 1 {
		e := &s.idl_edges[ei]
		if lit_val(s, e.lit) == VAL_TRUE {
			active_idx[active_count] = ei
			active_count += 1
		}
	}
	if active_count == 0 {
		return CREF_NONE
	}

	// Bellman-Ford over n iterations; n-th iteration relaxation indicates a negative cycle
	last_relaxed_v: i32 = -1
	for iter: i32 = 0; iter < n; iter += 1 {
		changed := false
		last_relaxed_v = -1
		for k: i32 = 0; k < active_count; k += 1 {
			ei := active_idx[k]
			e := &s.idl_edges[ei]
			// Edge: x_u - x_v <= w  <=>  dist[u] <= dist[v] + w
			cand := dist[e.v] + e.weight
			if cand < dist[e.u] {
				dist[e.u] = cand
				pred_edge[e.u] = ei
				last_relaxed_v = i32(e.u)
				changed = true
			}
		}
		if !changed {
			return CREF_NONE
		}
	}

	if last_relaxed_v < 0 {
		return CREF_NONE
	}

	// Walk back n steps to guarantee landing inside the negative cycle
	cur := last_relaxed_v
	for _ in 0..<n {
		ei := pred_edge[cur]
		if ei < 0 { return CREF_NONE }
		cur = i32(s.idl_edges[ei].v)
	}

	// Extract unique cycle edges to form a minimal theory conflict clause
	cycle_lits: [MAX_IDL_NODES]i32
	cycle_len: i32 = 0
	start := cur
	for step: i32 = 0; step < n; step += 1 {
		ei := pred_edge[cur]
		if ei < 0 { break }
		neg_l := lit_neg(s.idl_edges[ei].lit)
		// Avoid duplicate literals
		dup := false
		for j: i32 = 0; j < cycle_len; j += 1 {
			if cycle_lits[j] == neg_l {
				dup = true
				break
			}
		}
		if !dup && cycle_len < MAX_IDL_NODES {
			cycle_lits[cycle_len] = neg_l
			cycle_len += 1
		}
		cur = i32(s.idl_edges[ei].v)
		if cur == start {
			break
		}
	}

	if cycle_len == 0 {
		return CREF_NONE
	}

	s.stats.theory_confls += 1
	// Materialize the theory conflict lemma in the clause arena (with learnt=true)
	if cycle_len == 1 {
		// Unit conflict clause: force level-0 contradiction if at level 0, or learn unit
		cref := alloc_clause_raw(s, cycle_lits[:cycle_len], true, 1)
		return cref
	}
	cref := alloc_clause_raw(s, cycle_lits[:cycle_len], true, i16(cycle_len))
	if cref >= 0 {
		attach_clause(s, cref)
	}
	return cref
}
