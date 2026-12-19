package main

SAT_MAX_VARS    :: 256
SAT_MAX_LITS    :: 512 // 2 * SAT_MAX_VARS
SAT_MAX_CLAUSES :: 6144
SAT_MAX_POOL    :: 49152

Sat_Status :: enum i32 {
	UNSAT = 0,
	SAT   = 1,
	LIMIT = 2,
}

Sat_Clause :: struct {
	offset:  i32,
	length:  i32,
	learned: bool,
}

Sat_Solver :: struct {
	num_vars:     i32,
	num_clauses:  i32,
	orig_clauses: i32,
	pool_len:     i32,

	lit_pool: [SAT_MAX_POOL]i32,
	clauses:  [SAT_MAX_CLAUSES]Sat_Clause,

	// Two-Watched Literals linked lists (watch index = (clause << 1) | slot)
	watch_head: [SAT_MAX_LITS]i32,
	watch_next: [SAT_MAX_CLAUSES * 2]i32,

	// Assignment & trail
	assign:     [SAT_MAX_VARS]i8,  // -1 unassigned, 0 false, 1 true
	saved_pol:  [SAT_MAX_VARS]i8,  // phase saving
	level:      [SAT_MAX_VARS]i32,
	reason:     [SAT_MAX_VARS]i32, // -1 decision, else clause index
	trail:      [SAT_MAX_VARS]i32, // assigned literals
	trail_len:  i32,
	trail_lim:  [SAT_MAX_VARS + 1]i32,
	dec_level:  i32,
	qhead:      i32,

	// VSIDS activity
	act:        [SAT_MAX_VARS]f64,
	act_inc:    f64,

	// Conflict analysis scratch
	seen:       [SAT_MAX_VARS]u8,
	learnt:     [SAT_MAX_VARS]i32,
	learnt_len: i32,

	// Stats
	conflicts:    u32,
	decisions:    u32,
	propagations: u32,
	restarts:     u32,
	unsat_empty:  bool,
}

g_sat: Sat_Solver

sat_lit :: proc "contextless" (v: i32, neg: bool) -> i32 {
	return (v << 1) | (neg ? i32(1) : i32(0))
}

sat_lit_var :: proc "contextless" (l: i32) -> i32 {
	return l >> 1
}

sat_lit_neg :: proc "contextless" (l: i32) -> i32 {
	return l ~ 1
}

sat_lit_val :: proc "contextless" (s: ^Sat_Solver, l: i32) -> i8 {
	v := s.assign[l >> 1]
	if v < 0 do return -1
	return v ~ i8(l & 1)
}

sat_init :: proc "contextless" (s: ^Sat_Solver, nvars: i32) {
	s.num_vars = nvars
	s.num_clauses = 0
	s.orig_clauses = 0
	s.pool_len = 0
	s.trail_len = 0
	s.dec_level = 0
	s.qhead = 0
	s.act_inc = 1.0
	s.conflicts = 0
	s.decisions = 0
	s.propagations = 0
	s.restarts = 0
	s.unsat_empty = false

	for i: i32 = 0; i < nvars; i += 1 {
		s.assign[i] = -1
		s.saved_pol[i] = 0
		s.level[i] = 0
		s.reason[i] = -1
		s.act[i] = 0.0
		s.seen[i] = 0
	}
	for l: i32 = 0; l < nvars * 2; l += 1 {
		s.watch_head[l] = -1
	}
}

sat_attach_watch :: proc "contextless" (s: ^Sat_Solver, ci: i32, slot: i32, lit: i32) {
	widx := (ci << 1) | slot
	s.watch_next[widx] = s.watch_head[lit]
	s.watch_head[lit] = widx
}

sat_enqueue :: proc "contextless" (s: ^Sat_Solver, lit: i32, from_clause: i32) -> bool {
	val := sat_lit_val(s, lit)
	if val == 1 do return true
	if val == 0 do return false
	v := lit >> 1
	s.assign[v] = i8(1 - (lit & 1))
	s.saved_pol[v] = s.assign[v]
	s.level[v] = s.dec_level
	s.reason[v] = from_clause
	s.trail[s.trail_len] = lit
	s.trail_len += 1
	return true
}

sat_add_clause :: proc "contextless" (s: ^Sat_Solver, lits: []i32, learned: bool) -> i32 {
	if s.unsat_empty do return -1
	if len(lits) == 0 {
		s.unsat_empty = true
		return -1
	}
	if len(lits) == 1 {
		if !sat_enqueue(s, lits[0], -1) {
			s.unsat_empty = true
		}
		return -1
	}
	if s.num_clauses >= SAT_MAX_CLAUSES || s.pool_len + i32(len(lits)) > SAT_MAX_POOL {
		return -1
	}
	ci := s.num_clauses
	s.num_clauses += 1
	if !learned do s.orig_clauses = s.num_clauses

	off := s.pool_len
	for i := 0; i < len(lits); i += 1 {
		s.lit_pool[s.pool_len] = lits[i]
		s.pool_len += 1
	}
	s.clauses[ci] = Sat_Clause{
		offset  = off,
		length  = i32(len(lits)),
		learned = learned,
	}
	sat_attach_watch(s, ci, 0, lits[0])
	sat_attach_watch(s, ci, 1, lits[1])
	return ci
}

// Two-Watched Literals unit propagation; returns conflicting clause index or -1
sat_propagate :: proc "contextless" (s: ^Sat_Solver) -> i32 {
	for s.qhead < s.trail_len {
		p := s.trail[s.qhead]
		s.qhead += 1
		s.propagations += 1
		false_lit := p ~ 1

		prev: i32 = -1
		cur := s.watch_head[false_lit]
		for cur >= 0 {
			nxt := s.watch_next[cur]
			ci := cur >> 1
			slot := cur & 1
			c := &s.clauses[ci]
			off := c.offset
			clen := c.length

			// Ensure false_lit is in lit_pool[off + 1]
			if s.lit_pool[off] == false_lit {
				// Swap positions 0 and 1, keeping watches consistent by updating slot meaning
				tmp := s.lit_pool[off]
				s.lit_pool[off] = s.lit_pool[off + 1]
				s.lit_pool[off + 1] = tmp
			}

			first := s.lit_pool[off]
			if sat_lit_val(s, first) == 1 {
				// Already satisfied by the other watched literal
				prev = cur
				cur = nxt
				continue
			}

			// Search for a non-false replacement literal in [2 .. clen-1]
			found_rep := false
			for k: i32 = 2; k < clen; k += 1 {
				cand := s.lit_pool[off + k]
				if sat_lit_val(s, cand) != 0 {
					s.lit_pool[off + 1] = cand
					s.lit_pool[off + k] = false_lit
					// Unlink `cur` from watch_head[false_lit]
					if prev < 0 {
						s.watch_head[false_lit] = nxt
					} else {
						s.watch_next[prev] = nxt
					}
					// Re-attach `cur` onto watch_head[cand]
					s.watch_next[cur] = s.watch_head[cand]
					s.watch_head[cand] = cur
					found_rep = true
					break
				}
			}

			if found_rep {
				cur = nxt
				continue
			}

			// No replacement found: unit propagation or conflict on `first`
			prev = cur
			cur = nxt
			_ = slot
			if !sat_enqueue(s, first, ci) {
				s.qhead = s.trail_len
				return ci
			}
		}
	}
	return -1
}

sat_bump_var :: proc "contextless" (s: ^Sat_Solver, v: i32) {
	s.act[v] += s.act_inc
	if s.act[v] > 1e100 {
		for i: i32 = 0; i < s.num_vars; i += 1 {
			s.act[i] *= 1e-100
		}
		s.act_inc *= 1e-100
	}
}

// 1-UIP Conflict Analysis: fills s.learnt[0..learnt_len-1] with asserting lit at [0], returns backjump level
sat_analyze :: proc "contextless" (s: ^Sat_Solver, confl_in: i32) -> i32 {
	s.learnt_len = 1 // reserve slot 0 for asserting 1-UIP literal
	path_c: i32 = 0
	p: i32 = -1
	confl := confl_in
	idx := s.trail_len - 1

	for {
		c := &s.clauses[confl]
		start: i32 = (p == -1) ? 0 : 1
		// Note: when resolving on p, lit_pool[off] is p (the propagated lit)
		for j: i32 = start; j < c.length; j += 1 {
			q := s.lit_pool[c.offset + j]
			v := q >> 1
			if p != -1 && v == (p >> 1) do continue
			if s.seen[v] == 0 && s.level[v] > 0 {
				s.seen[v] = 1
				sat_bump_var(s, v)
				if s.level[v] >= s.dec_level {
					path_c += 1
				} else {
					s.learnt[s.learnt_len] = q
					s.learnt_len += 1
				}
			}
		}

		// Walk back along trail to find next seen literal at current decision level
		for idx >= 0 && s.seen[s.trail[idx] >> 1] == 0 {
			idx -= 1
		}
		p = s.trail[idx]
		idx -= 1
		s.seen[p >> 1] = 0
		path_c -= 1
		if path_c <= 0 do break
		confl = s.reason[p >> 1]
		if confl < 0 do break
	}

	s.learnt[0] = p ~ 1

	// Clear seen flags for lower-level literals in learnt clause and find backjump level
	bt_level: i32 = 0
	if s.learnt_len > 1 {
		max_idx: i32 = 1
		for i: i32 = 1; i < s.learnt_len; i += 1 {
			lv := s.level[s.learnt[i] >> 1]
			if lv > bt_level {
				bt_level = lv
				max_idx = i
			}
		}
		// Move highest-level literal to slot 1 so 2WL watches [0] and [1]
		tmp := s.learnt[1]
		s.learnt[1] = s.learnt[max_idx]
		s.learnt[max_idx] = tmp
	}

	for i: i32 = 1; i < s.learnt_len; i += 1 {
		s.seen[s.learnt[i] >> 1] = 0
	}
	return bt_level
}

sat_backjump :: proc "contextless" (s: ^Sat_Solver, target_level: i32) {
	if s.dec_level <= target_level do return
	lim := s.trail_lim[target_level]
	for i := s.trail_len - 1; i >= lim; i -= 1 {
		v := s.trail[i] >> 1
		s.assign[v] = -1
		s.reason[v] = -1
	}
	s.trail_len = lim
	s.qhead = lim
	s.dec_level = target_level
}

sat_pick_branch_var :: proc "contextless" (s: ^Sat_Solver) -> i32 {
	best_v: i32 = -1
	best_a: f64 = -1.0
	for v: i32 = 0; v < s.num_vars; v += 1 {
		if s.assign[v] < 0 {
			if best_v < 0 || s.act[v] > best_a {
				best_v = v
				best_a = s.act[v]
			}
		}
	}
	return best_v
}

sat_luby :: proc "contextless" (x_in: u32) -> u32 {
	x := x_in
	size: u32 = 1
	seq: u32 = 0
	for size < x + 1 {
		seq += 1
		size = 2 * size + 1
	}
	for size - 1 != x {
		size = (size - 1) >> 1
		seq -= 1
		if x >= size do x -= size
	}
	return u32(1) << seq
}

sat_solve :: proc "contextless" (s: ^Sat_Solver, max_conflicts: u32) -> Sat_Status {
	if s.unsat_empty do return .UNSAT

	restart_idx: u32 = 0
	next_restart := sat_luby(restart_idx) * 32

	for {
		confl := sat_propagate(s)
		if confl >= 0 {
			s.conflicts += 1
			if s.dec_level == 0 do return .UNSAT
			if s.conflicts >= max_conflicts do return .LIMIT

			bt_level := sat_analyze(s, confl)
			sat_backjump(s, bt_level)

			if s.learnt_len == 1 {
				if !sat_enqueue(s, s.learnt[0], -1) do return .UNSAT
			} else {
				ci := sat_add_clause(s, s.learnt[:s.learnt_len], true)
				if ci >= 0 {
					sat_enqueue(s, s.learnt[0], ci)
				}
			}
			s.act_inc *= 1.0526315789473684 // 1 / 0.95

			if s.conflicts >= next_restart {
				s.restarts += 1
				restart_idx += 1
				next_restart = s.conflicts + sat_luby(restart_idx) * 32
				sat_backjump(s, 0)
			}
		} else {
			v := sat_pick_branch_var(s)
			if v < 0 do return .SAT
			s.decisions += 1
			s.trail_lim[s.dec_level] = s.trail_len
			s.dec_level += 1
			lit := sat_lit(v, s.saved_pol[v] == 0)
			sat_enqueue(s, lit, -1)
		}
	}
}

sat_verify_model :: proc "contextless" (s: ^Sat_Solver) -> bool {
	for ci: i32 = 0; ci < s.orig_clauses; ci += 1 {
		c := &s.clauses[ci]
		ok := false
		for j: i32 = 0; j < c.length; j += 1 {
			if sat_lit_val(s, s.lit_pool[c.offset + j]) == 1 {
				ok = true
				break
			}
		}
		if !ok do return false
	}
	return true
}

// Structured CNF Benchmark Generators & Runner
run_cdcl_sat_suite :: proc "contextless" (h_in: u64) -> (u64, bool) {
	h := h_in
	s := &g_sat

	// Instance 1: 3-Coloring of a 36-vertex planar-grid + diagonal graph (SAT)
	{
		N :: 36
		sat_init(s, N * 3)
		for v: i32 = 0; v < N; v += 1 {
			// At least one color
			c3 := [3]i32{sat_lit(v * 3 + 0, false), sat_lit(v * 3 + 1, false), sat_lit(v * 3 + 2, false)}
			sat_add_clause(s, c3[:], false)
			// At most one color
			for a: i32 = 0; a < 3; a += 1 {
				for b: i32 = a + 1; b < 3; b += 1 {
					c2 := [2]i32{sat_lit(v * 3 + a, true), sat_lit(v * 3 + b, true)}
					sat_add_clause(s, c2[:], false)
				}
			}
		}
		// 6x6 grid edges + non-K4 diagonal chords
		for r: i32 = 0; r < 6; r += 1 {
			for c: i32 = 0; c < 6; c += 1 {
				u := r * 6 + c
				if c + 1 < 6 {
					w := r * 6 + (c + 1)
					for col: i32 = 0; col < 3; col += 1 {
						e := [2]i32{sat_lit(u * 3 + col, true), sat_lit(w * 3 + col, true)}
						sat_add_clause(s, e[:], false)
					}
				}
				if r + 1 < 6 {
					w := (r + 1) * 6 + c
					for col: i32 = 0; col < 3; col += 1 {
						e := [2]i32{sat_lit(u * 3 + col, true), sat_lit(w * 3 + col, true)}
						sat_add_clause(s, e[:], false)
					}
				}
				if r + 1 < 6 && c + 1 < 6 && ((r + c) & 1) == 0 {
					w := (r + 1) * 6 + (c + 1)
					for col: i32 = 0; col < 3; col += 1 {
						e := [2]i32{sat_lit(u * 3 + col, true), sat_lit(w * 3 + col, true)}
						sat_add_clause(s, e[:], false)
					}
				}
			}
		}
		if sat_solve(s, 20000) != .SAT || !sat_verify_model(s) do return 0xDEAD1001, false
		h = fnv1a_u64(h, u64(s.conflicts) << 32 | u64(s.propagations))
		for v: i32 = 0; v < N * 3; v += 1 {
			h = fnv1a_i32(h, i32(s.assign[v]))
		}
	}

	// Instance 2: 12-Queens CNF (144 vars, ~2800 clauses) -> SAT
	{
		Q :: 12
		sat_init(s, Q * Q)
		row_lits: [Q]i32
		for r: i32 = 0; r < Q; r += 1 {
			for c: i32 = 0; c < Q; c += 1 {
				row_lits[c] = sat_lit(r * Q + c, false)
			}
			sat_add_clause(s, row_lits[:], false)
			// At most one per row & per col
			for c1: i32 = 0; c1 < Q; c1 += 1 {
				for c2: i32 = c1 + 1; c2 < Q; c2 += 1 {
					e1 := [2]i32{sat_lit(r * Q + c1, true), sat_lit(r * Q + c2, true)}
					sat_add_clause(s, e1[:], false)
					e2 := [2]i32{sat_lit(c1 * Q + r, true), sat_lit(c2 * Q + r, true)}
					sat_add_clause(s, e2[:], false)
				}
			}
		}
		// Diagonal attacks
		for r1: i32 = 0; r1 < Q; r1 += 1 {
			for c1: i32 = 0; c1 < Q; c1 += 1 {
				for d: i32 = 1; d < Q; d += 1 {
					if r1 + d < Q && c1 + d < Q {
						e := [2]i32{sat_lit(r1 * Q + c1, true), sat_lit((r1 + d) * Q + (c1 + d), true)}
						sat_add_clause(s, e[:], false)
					}
					if r1 + d < Q && c1 - d >= 0 {
						e := [2]i32{sat_lit(r1 * Q + c1, true), sat_lit((r1 + d) * Q + (c1 - d), true)}
						sat_add_clause(s, e[:], false)
					}
				}
			}
		}
		if sat_solve(s, 30000) != .SAT || !sat_verify_model(s) do return 0xDEAD1002, false
		h = fnv1a_u64(h, u64(s.conflicts) << 32 | u64(s.decisions))
		for r: i32 = 0; r < Q; r += 1 {
			for c: i32 = 0; c < Q; c += 1 {
				if s.assign[r * Q + c] == 1 {
					h = fnv1a_i32(h, r * 31 + c)
				}
			}
		}
	}

	// Instance 3: Pigeonhole Principle PHP(6, 5) -> proven UNSAT
	{
		P :: 6
		H :: 5
		sat_init(s, P * H)
		plits: [H]i32
		for p: i32 = 0; p < P; p += 1 {
			for hole: i32 = 0; hole < H; hole += 1 {
				plits[hole] = sat_lit(p * H + hole, false)
			}
			sat_add_clause(s, plits[:], false)
		}
		for hole: i32 = 0; hole < H; hole += 1 {
			for p1: i32 = 0; p1 < P; p1 += 1 {
				for p2: i32 = p1 + 1; p2 < P; p2 += 1 {
					e := [2]i32{sat_lit(p1 * H + hole, true), sat_lit(p2 * H + hole, true)}
					sat_add_clause(s, e[:], false)
				}
			}
		}
		if sat_solve(s, 20000) != .UNSAT do return 0xDEAD1003, false
		h = fnv1a_u64(h, u64(s.conflicts) << 32 | u64(s.propagations))
	}

	// Instance 4..6: 3 Random 3-SAT instances near phase transition (48 vars, 204 clauses)
	rng: u64 = 0x5A7C0DE123456789
	for inst: i32 = 0; inst < 3; inst += 1 {
		NV :: 48
		NC :: 204
		sat_init(s, NV)
		for ci: i32 = 0; ci < NC; ci += 1 {
			v0 := i32(splitmix64(&rng) % NV)
			v1 := i32(splitmix64(&rng) % NV)
			if v1 == v0 do v1 = (v1 + 1) % NV
			v2 := i32(splitmix64(&rng) % NV)
			for v2 == v0 || v2 == v1 do v2 = (v2 + 1) % NV
			bits := splitmix64(&rng)
			cl := [3]i32{
				sat_lit(v0, (bits & 1) != 0),
				sat_lit(v1, (bits & 2) != 0),
				sat_lit(v2, (bits & 4) != 0),
			}
			sat_add_clause(s, cl[:], false)
		}
		st := sat_solve(s, 25000)
		if st == .LIMIT do return 0xDEAD1004, false
		if st == .SAT && !sat_verify_model(s) do return 0xDEAD1005, false
		h = fnv1a_i32(h, i32(st))
		h = fnv1a_u64(h, u64(s.conflicts) << 32 | u64(s.propagations))
	}

	return h, true
}
