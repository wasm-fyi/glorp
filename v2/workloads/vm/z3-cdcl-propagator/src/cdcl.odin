package main

SolveResult :: enum u8 {
	SAT   = 1,
	UNSAT = 2,
	ABORT = 3,
}

solver_init :: proc "contextless" (s: ^Solver, num_vars: i32) {
	s.num_vars = num_vars
	s.orig_clauses = 0
	s.num_clauses = 0
	s.lit_pool_len = 0
	s.decision_level = 0
	s.qhead = 0
	s.trail_len = 0
	s.trail_lim_len = 0
	s.ok = true

	s.watch_pool_len = 0
	s.watch_free = -1

	s.var_inc = 1.0
	s.var_decay = 0.95
	s.heap_len = 0

	s.learnt_len = 0
	s.lbd_stamp = 0

	s.lbd_ema_fast = 0.0
	s.lbd_ema_slow = 0.0
	s.luby_index = 0
	s.next_reduce_lim = 256

	s.has_theory = false
	s.idl_nodes = 0
	s.idl_edges_len = 0

	s.stats = SolverStats{}

	for v: i32 = 0; v < num_vars; v += 1 {
		s.assigns[v] = VAL_UNASSIGNED
		s.saved_phase[v] = VAL_FALSE
		s.level[v] = 0
		s.reason[v] = CREF_NONE
		s.seen[v] = false
		s.activity[v] = 0.0
		s.heap_pos[v] = -1
		s.lbd_marks[v] = 0
		s.var_to_edge[v] = -1
		s.watch_head[v << 1] = -1
		s.watch_head[(v << 1) | 1] = -1
		heap_insert(s, v)
	}
}

alloc_clause_raw :: proc "contextless" (s: ^Solver, lits: []i32, learnt: bool, lbd: i16) -> i32 {
	sz := i32(len(lits))
	if s.num_clauses >= MAX_CLAUSES || s.lit_pool_len + sz > MAX_LITS {
		s.ok = false
		return CREF_NONE
	}
	cref := s.num_clauses
	s.num_clauses += 1
	off := s.lit_pool_len
	s.lit_pool_len += sz
	for i: i32 = 0; i < sz; i += 1 {
		s.lit_pool[off + i] = lits[i]
	}
	s.clauses[cref] = ClauseHeader{
		offset = off,
		size   = sz,
		lbd    = lbd,
		learnt = learnt,
		used   = false,
		dead   = false,
	}
	return cref
}

add_clause :: proc "contextless" (s: ^Solver, raw_lits: []i32) -> bool {
	if !s.ok {
		return false
	}
	// Simplify at level 0: deduplicate, drop false literals, check tautology / true literals
	tmp: [MAX_VARS]i32
	n: i32 = 0
	for i := 0; i < len(raw_lits); i += 1 {
		l := raw_lits[i]
		v := lit_val(s, l)
		if v == VAL_TRUE {
			return true
		}
		if v == VAL_FALSE {
			continue
		}
		dup := false
		for j: i32 = 0; j < n; j += 1 {
			if tmp[j] == l {
				dup = true
				break
			}
			if tmp[j] == lit_neg(l) {
				return true // tautology
			}
		}
		if !dup && n < MAX_VARS {
			tmp[n] = l
			n += 1
		}
	}

	if n == 0 {
		s.ok = false
		return false
	}
	if n == 1 {
		unchecked_enqueue(s, tmp[0], CREF_NONE)
		confl := propagate(s)
		if confl != CREF_NONE {
			s.ok = false
			return false
		}
		return true
	}

	cref := alloc_clause_raw(s, tmp[:n], false, i16(n))
	if cref < 0 {
		return false
	}
	s.orig_clauses = s.num_clauses
	attach_clause(s, cref)
	return true
}

compute_lbd :: proc "contextless" (s: ^Solver, lits: []i32) -> i16 {
	s.lbd_stamp += 1
	stamp := s.lbd_stamp
	cnt: i16 = 0
	for i := 0; i < len(lits); i += 1 {
		lvl := s.level[lit_var(lits[i])]
		if lvl > 0 && s.lbd_marks[lvl] != stamp {
			s.lbd_marks[lvl] = stamp
			cnt += 1
		}
	}
	if cnt < 1 { cnt = 1 }
	return cnt
}

// 1-UIP conflict analysis with local reason-subsumption minimization
analyze :: proc "contextless" (s: ^Solver, confl_in: i32) -> (bt_level: i32, lbd: i16) {
	confl := confl_in
	// Ensure decision_level matches max literal level in confl (relevant for theory lemmas)
	c0 := &s.clauses[confl]
	max_lvl: i32 = 0
	for i: i32 = 0; i < c0.size; i += 1 {
		lvl := s.level[lit_var(s.lit_pool[c0.offset + i])]
		if lvl > max_lvl { max_lvl = lvl }
	}
	if max_lvl < s.decision_level {
		cancel_until(s, max_lvl)
	}
	if s.decision_level == 0 {
		s.learnt_len = 0
		return 0, 0
	}

	s.learnt_len = 1 // reserve slot 0 for asserting literal
	path_c: i32 = 0
	p := LIT_UNDEF
	idx := s.trail_len - 1

	for {
		c := &s.clauses[confl]
		if c.learnt {
			c.used = true
		}
		start: i32 = (p == LIT_UNDEF) ? 0 : 1
		for j := start; j < c.size; j += 1 {
			q := s.lit_pool[c.offset + j]
			v := lit_var(q)
			if !s.seen[v] && s.level[v] > 0 {
				var_bump_activity(s, v)
				s.seen[v] = true
				if s.level[v] >= s.decision_level {
					path_c += 1
				} else {
					s.learnt_buf[s.learnt_len] = q
					s.learnt_len += 1
				}
			}
		}

		for idx >= 0 && !s.seen[lit_var(s.trail[idx])] {
			idx -= 1
		}
		if idx < 0 {
			break
		}
		p = s.trail[idx]
		confl = s.reason[lit_var(p)]
		s.seen[lit_var(p)] = false
		path_c -= 1
		idx -= 1

		if path_c <= 0 || confl == CREF_NONE {
			break
		}
	}

	s.learnt_buf[0] = lit_neg(p)

	// Local clause minimization: remove literals whose entire reason clause is already seen or level 0
	rem_buf: [MAX_VARS]i32
	rem_len: i32 = 0
	write_idx: i32 = 1
	for i: i32 = 1; i < s.learnt_len; i += 1 {
		q := s.learnt_buf[i]
		r_cref := s.reason[lit_var(q)]
		redundant := false
		if r_cref >= 0 {
			rc := &s.clauses[r_cref]
			redundant = true
			for j: i32 = 1; j < rc.size; j += 1 {
				rv := lit_var(s.lit_pool[rc.offset + j])
				if !s.seen[rv] && s.level[rv] > 0 {
					redundant = false
					break
				}
			}
		}
		if !redundant {
			s.learnt_buf[write_idx] = q
			write_idx += 1
		} else {
			rem_buf[rem_len] = lit_var(q)
			rem_len += 1
		}
	}
	s.learnt_len = write_idx

	// Clear seen marks for both kept and removed literals
	for i: i32 = 0; i < s.learnt_len; i += 1 {
		s.seen[lit_var(s.learnt_buf[i])] = false
	}
	for i: i32 = 0; i < rem_len; i += 1 {
		s.seen[rem_buf[i]] = false
	}

	// Find backtrack level and swap highest-level literal to position 1
	bt_level = 0
	if s.learnt_len > 1 {
		max_i: i32 = 1
		max_l := s.level[lit_var(s.learnt_buf[1])]
		for i: i32 = 2; i < s.learnt_len; i += 1 {
			l := s.level[lit_var(s.learnt_buf[i])]
			if l > max_l {
				max_l = l
				max_i = i
			}
		}
		s.learnt_buf[1], s.learnt_buf[max_i] = s.learnt_buf[max_i], s.learnt_buf[1]
		bt_level = max_l
	}

	lbd = compute_lbd(s, s.learnt_buf[:s.learnt_len])
	return bt_level, lbd
}

luby :: proc "contextless" (y: f64, x_in: u32) -> u32 {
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
		x = x % size
	}
	// Saturating float-to-int conversion via f64 power
	res: f64 = 1.0
	for _ in 0..<seq {
		res *= y
	}
	return u32(res)
}

reduce_clause_db :: proc "contextless" (s: ^Solver) {
	s.stats.db_cleanups += 1
	// Protect variables currently serving as reasons on trail
	for i := s.orig_clauses; i < s.num_clauses; i += 1 {
		c := &s.clauses[i]
		if c.dead || !c.learnt {
			continue
		}
		if c.size <= 2 || c.lbd <= 2 || c.used {
			c.used = false
			continue
		}
		l0 := s.lit_pool[c.offset]
		if s.reason[lit_var(l0)] == i {
			continue
		}
		detach_clause(s, i)
	}
}

pick_branch_lit :: proc "contextless" (s: ^Solver) -> i32 {
	for s.heap_len > 0 {
		v := heap_pop_max(s)
		if v >= 0 && s.assigns[v] == VAL_UNASSIGNED {
			sign := (s.saved_phase[v] == VAL_TRUE) ? i32(0) : i32(1)
			return mk_lit(v, sign)
		}
	}
	return LIT_UNDEF
}

solve :: proc "contextless" (s: ^Solver, max_conflicts: u64) -> SolveResult {
	if !s.ok {
		return .UNSAT
	}

	// Initial level-0 propagation + theory check
	if propagate(s) != CREF_NONE {
		s.ok = false
		return .UNSAT
	}
	if theory_check_consistency(s) != CREF_NONE {
		s.ok = false
		return .UNSAT
	}

	confl_since_restart: u64 = 0
	restart_thresh := u64(luby(2.0, s.luby_index)) * 32

	for {
		confl := propagate(s)
		if confl == CREF_NONE && s.has_theory {
			confl = theory_check_consistency(s)
		}

		if confl != CREF_NONE {
			s.stats.conflicts += 1
			confl_since_restart += 1
			if s.stats.conflicts >= max_conflicts {
				return .ABORT
			}
			if s.decision_level == 0 {
				s.ok = false
				return .UNSAT
			}

			bt_level, lbd := analyze(s, confl)
			if s.learnt_len == 0 {
				s.ok = false
				return .UNSAT
			}

			// Update Glucose fast/slow LBD EMAs
			f_lbd := f64(lbd)
			if s.stats.conflicts == 1 {
				s.lbd_ema_fast = f_lbd
				s.lbd_ema_slow = f_lbd
			} else {
				s.lbd_ema_fast = s.lbd_ema_fast * (1.0 - 0.03) + f_lbd * 0.03
				s.lbd_ema_slow = s.lbd_ema_slow * (1.0 - 0.0001) + f_lbd * 0.0001
			}

			cancel_until(s, bt_level)

			if s.learnt_len == 1 {
				unchecked_enqueue(s, s.learnt_buf[0], CREF_NONE)
			} else {
				cref := alloc_clause_raw(s, s.learnt_buf[:s.learnt_len], true, lbd)
				if cref < 0 {
					return .ABORT
				}
				s.stats.learnt_total += 1
				attach_clause(s, cref)
				unchecked_enqueue(s, s.learnt_buf[0], cref)
			}

			s.var_inc *= (1.0 / s.var_decay)

			if s.stats.conflicts >= s.next_reduce_lim {
				reduce_clause_db(s)
				s.next_reduce_lim = s.stats.conflicts + 256
			}

			// Restart check (Glucose EMA trigger or Luby fallback)
			ema_restart := (s.stats.conflicts > 64) && (s.lbd_ema_fast * 0.8 > s.lbd_ema_slow)
			if confl_since_restart >= restart_thresh || ema_restart {
				s.stats.restarts += 1
				confl_since_restart = 0
				s.luby_index += 1
				restart_thresh = u64(luby(2.0, s.luby_index)) * 32
				cancel_until(s, 0)
			}
		} else {
			// No conflict: make a decision
			next := pick_branch_lit(s)
			if next == LIT_UNDEF {
				return .SAT
			}
			s.stats.decisions += 1
			new_decision_level(s)
			unchecked_enqueue(s, next, CREF_NONE)
		}
	}
}
