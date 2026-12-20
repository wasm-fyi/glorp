package main

g_ws: SolverWorkspace

fnv1a_u64 :: proc "contextless" (h_in: u64, v_in: u64) -> u64 {
	h := h_in
	h ~= v_in
	h *= 1099511628211
	return h
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

build_rcpsp_instance :: proc "contextless" (
	id: i32,
	n_tasks: i32,
	cap: i32,
	horizon: i32,
	seed_in: u64,
) -> SchedProblem {
	prob: SchedProblem
	prob.id = id
	prob.n_tasks = n_tasks
	prob.capacity = cap
	prob.horizon = horizon
	rng := seed_in

	for i := 0; i < int(n_tasks); i += 1 {
		dur := i32(3 + (splitmix64(&rng) % 7))
		dem := i32(2 + (splitmix64(&rng) % u64(cap - 2)))
		if (i % 5) == 0 {
			// High-demand tasks trigger strong edge-finding bounds
			dem = cap - 1 - i32(splitmix64(&rng) % 2)
			if dem < 1 { dem = 1 }
		}
		release := i32((splitmix64(&rng) % 10))
		prob.tasks[i] = Task{
			id = i32(i),
			est = release,
			lct = horizon,
			dur = dur,
			demand = dem,
		}
	}

	// Build sparse DAG precedence chains (u < v guarantees acyclic)
	p_cnt := 0
	for v := 2; v < int(n_tasks) && p_cnt < MAX_PREC; v += 1 {
		u1 := v - 1 - int(splitmix64(&rng) % 2)
		if u1 >= 0 && (splitmix64(&rng) % 100) < 55 {
			prob.precs[p_cnt] = PrecEdge{pred = i32(u1), succ = i32(v)}
			p_cnt += 1
		}
		if v >= 4 && p_cnt < MAX_PREC && (splitmix64(&rng) % 100) < 30 {
			u2 := v - 3 - int(splitmix64(&rng) % 2)
			if u2 >= 0 {
				prob.precs[p_cnt] = PrecEdge{pred = i32(u2), succ = i32(v)}
				p_cnt += 1
			}
		}
	}
	prob.n_prec = i32(p_cnt)
	return prob
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	g_ws = {}
	h := u64(14695981039346656037)

	probs := [4]SchedProblem{
		build_rcpsp_instance(1, 18, 8,  140, 0x5C4E_0001),
		build_rcpsp_instance(2, 22, 10, 160, 0x5C4E_0002),
		build_rcpsp_instance(3, 26, 9,  190, 0x5C4E_0003),
		build_rcpsp_instance(4, 30, 12, 210, 0x5C4E_0004),
	}

	for i := 0; i < 4; i += 1 {
		res := solve_cumulative(&probs[i], &g_ws)
		if !validate_schedule(&probs[i], &res) {
			return u64(0xDEAD_0000_0000_0000) | u64(probs[i].id)
		}
		h = fnv1a_u64(h, u64(probs[i].id))
		h = fnv1a_u64(h, u64(res.makespan))
		h = fnv1a_u64(h, u64(res.stats.prec_pushes))
		h = fnv1a_u64(h, u64(res.stats.tt_pushes))
		h = fnv1a_u64(h, u64(res.stats.ef_pushes))
		h = fnv1a_u64(h, u64(res.stats.overload_fails))
		h = fnv1a_u64(h, u64(res.stats.nodes))
		h = fnv1a_u64(h, u64(res.stats.backtracks))
		for ti := 0; ti < int(probs[i].n_tasks); ti += 1 {
			h = fnv1a_u64(h, u64(res.starts[ti]))
		}
	}

	return h
}
