package main

SolverResult :: struct {
	solved:   bool,
	makespan: i32,
	starts:   [MAX_TASKS]i32,
	stats:    SchedStats,
}

SolverWorkspace :: struct {
	profile: [MAX_HORIZON]i32,
	tree:    ThetaTree,
	stats:   SchedStats,
	best_mk: i32,
	best_st: [MAX_TASKS]i32,
}

propagate_fixpoint :: proc "contextless" (
	prob: ^SchedProblem,
	st: ^SchedState,
	ws: ^SolverWorkspace,
) -> bool {
	for iter := 0; iter < 64; iter += 1 {
		ok_p, ch_p := propagate_precedence(prob, st, &ws.stats)
		if !ok_p { return false }

		ok_t, ch_t := propagate_timetable(prob, st, &ws.profile, &ws.stats)
		if !ok_t { return false }

		ok_e, ch_e := propagate_edge_finding(prob, st, &ws.tree, &ws.stats)
		if !ok_e { return false }

		if !(ch_p || ch_t || ch_e) {
			break
		}
	}

	// Enforce makespan upper bound < best_mk
	for i := 0; i < int(prob.n_tasks); i += 1 {
		if st.lct[i] >= ws.best_mk {
			st.lct[i] = ws.best_mk - 1
		}
		if st.est[i] + prob.tasks[i].dur > st.lct[i] {
			return false
		}
	}
	return true
}

bnb_schedule :: proc "contextless" (
	prob: ^SchedProblem,
	st_in: SchedState,
	ws: ^SolverWorkspace,
	node_limit: u32,
) {
	if ws.stats.nodes >= node_limit {
		return
	}
	ws.stats.nodes += 1

	st := st_in
	if !propagate_fixpoint(prob, &st, ws) {
		ws.stats.backtracks += 1
		return
	}

	// Lower bound on makespan = max_i (est[i] + dur[i])
	lb := i32(0)
	best_u := -1
	best_slack := i32(1_000_000_000)
	best_est := i32(1_000_000_000)

	n := int(prob.n_tasks)
	for i := 0; i < n; i += 1 {
		ect := st.est[i] + prob.tasks[i].dur
		if ect > lb {
			lb = ect
		}
		slack := st.lct[i] - ect
		if slack > 0 {
			// Branch on unfixed task with smallest est (tie-break smallest slack, largest demand)
			if st.est[i] < best_est || (st.est[i] == best_est && slack < best_slack) {
				best_est = st.est[i]
				best_slack = slack
				best_u = i
			}
		}
	}

	if lb >= ws.best_mk {
		ws.stats.backtracks += 1
		return
	}

	if best_u == -1 {
		// All tasks have est + dur == lct -> valid schedule!
		ws.best_mk = lb
		for i := 0; i < n; i += 1 {
			ws.best_st[i] = st.est[i]
		}
		return
	}

	// Branch 1: fix start[best_u] = est[best_u] (lct[best_u] = est[best_u] + dur[best_u])
	dur_u := prob.tasks[best_u].dur
	t0 := st.est[best_u]
	left := st
	left.lct[best_u] = t0 + dur_u
	bnb_schedule(prob, left, ws, node_limit)

	// Branch 2: forbid t0 => est[best_u] >= t0 + 1
	if ws.stats.nodes < node_limit && t0 + 1 + dur_u <= st.lct[best_u] {
		right := st
		right.est[best_u] = t0 + 1
		bnb_schedule(prob, right, ws, node_limit)
	}
}

solve_cumulative :: proc "contextless" (prob: ^SchedProblem, ws: ^SolverWorkspace) -> SolverResult {
	ws.stats = {}
	ws.best_mk = prob.horizon + 1

	st: SchedState
	for i := 0; i < int(prob.n_tasks); i += 1 {
		st.est[i] = prob.tasks[i].est
		st.lct[i] = prob.tasks[i].lct
	}

	bnb_schedule(prob, st, ws, 6000)

	res: SolverResult
	res.solved = ws.best_mk <= prob.horizon
	res.makespan = ws.best_mk
	res.stats = ws.stats
	for i := 0; i < int(prob.n_tasks); i += 1 {
		res.starts[i] = ws.best_st[i]
	}
	return res
}

validate_schedule :: proc "contextless" (prob: ^SchedProblem, res: ^SolverResult) -> bool {
	if !res.solved {
		return false
	}
	n := int(prob.n_tasks)
	mk := i32(0)
	usage: [MAX_HORIZON]i32

	for i := 0; i < n; i += 1 {
		s := res.starts[i]
		e := s + prob.tasks[i].dur
		if s < prob.tasks[i].est || e > prob.tasks[i].lct || e > res.makespan {
			return false
		}
		if e > mk {
			mk = e
		}
		for t := int(s); t < int(e); t += 1 {
			if t < 0 || t >= MAX_HORIZON {
				return false
			}
			usage[t] += prob.tasks[i].demand
			if usage[t] > prob.capacity {
				return false
			}
		}
	}
	if mk != res.makespan {
		return false
	}
	for ei := 0; ei < int(prob.n_prec); ei += 1 {
		e := prob.precs[ei]
		if res.starts[e.pred] + prob.tasks[e.pred].dur > res.starts[e.succ] {
			return false
		}
	}
	return true
}
