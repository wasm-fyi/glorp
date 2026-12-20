package main

NEG_INF :: i64(-1_000_000_000_000)

theta_clear :: proc "contextless" (tree: ^ThetaTree) {
	for i := 0; i < TREE_NODES; i += 1 {
		tree.nodes[i] = ThetaNode{sum_e = 0, env = NEG_INF}
	}
}

theta_build_order :: proc "contextless" (
	prob: ^SchedProblem,
	st: ^SchedState,
	tree: ^ThetaTree,
) {
	n := int(prob.n_tasks)
	for i := 0; i < n; i += 1 {
		tree.est_ord[i] = i32(i)
		tree.lct_ord[i] = i32(i)
	}
	// Insertion sort est_ord by st.est ascending
	for i := 1; i < n; i += 1 {
		key := tree.est_ord[i]
		ke := st.est[key]
		j := i - 1
		for j >= 0 && st.est[tree.est_ord[j]] > ke {
			tree.est_ord[j + 1] = tree.est_ord[j]
			j -= 1
		}
		tree.est_ord[j + 1] = key
	}
	for pos := 0; pos < n; pos += 1 {
		tree.task_pos[tree.est_ord[pos]] = i32(pos)
	}
	// Insertion sort lct_ord by st.lct ascending
	for i := 1; i < n; i += 1 {
		key := tree.lct_ord[i]
		kl := st.lct[key]
		j := i - 1
		for j >= 0 && st.lct[tree.lct_ord[j]] > kl {
			tree.lct_ord[j + 1] = tree.lct_ord[j]
			j -= 1
		}
		tree.lct_ord[j + 1] = key
	}
}

theta_set_leaf :: proc "contextless" (
	tree: ^ThetaTree,
	pos: int,
	sum_e: i64,
	env: i64,
) {
	idx := TREE_LEAVES + pos
	tree.nodes[idx] = ThetaNode{sum_e = sum_e, env = env}
	idx >>= 1
	for idx >= 1 {
		l := tree.nodes[idx * 2]
		r := tree.nodes[idx * 2 + 1]
		se := l.sum_e + r.sum_e
		e1 := r.env
		e2 := l.env + r.sum_e
		if l.env == NEG_INF {
			e2 = NEG_INF
		}
		tree.nodes[idx] = ThetaNode{sum_e = se, env = e1 > e2 ? e1 : e2}
		idx >>= 1
	}
}

ceil_div_pos :: proc "contextless" (num: i64, den: i64) -> i64 {
	return (num + den - 1) / den
}

edge_finding_pass :: proc "contextless" (
	n: int,
	cap: i64,
	est: ^[MAX_TASKS]i32,
	lct: ^[MAX_TASKS]i32,
	dur: ^[MAX_TASKS]i32,
	dem: ^[MAX_TASKS]i32,
	tree: ^ThetaTree,
	stats: ^SchedStats,
) -> (ok: bool, changed: bool) {
	// Sort est_ord and lct_ord
	for i := 0; i < n; i += 1 {
		tree.est_ord[i] = i32(i)
		tree.lct_ord[i] = i32(i)
	}
	for i := 1; i < n; i += 1 {
		key := tree.est_ord[i]
		ke := est[key]
		j := i - 1
		for j >= 0 && est[tree.est_ord[j]] > ke {
			tree.est_ord[j + 1] = tree.est_ord[j]
			j -= 1
		}
		tree.est_ord[j + 1] = key
	}
	for pos := 0; pos < n; pos += 1 {
		tree.task_pos[tree.est_ord[pos]] = i32(pos)
	}
	for i := 1; i < n; i += 1 {
		key := tree.lct_ord[i]
		kl := lct[key]
		j := i - 1
		for j >= 0 && lct[tree.lct_ord[j]] > kl {
			tree.lct_ord[j + 1] = tree.lct_ord[j]
			j -= 1
		}
		tree.lct_ord[j + 1] = key
	}

	theta_clear(tree)
	in_omega: [MAX_TASKS]bool
	new_est: [MAX_TASKS]i32
	for i := 0; i < n; i += 1 {
		new_est[i] = est[i]
	}

	// Sweep lct bounds ascending (Vilim Overload Check + Edge-Finding)
	k_idx := 0
	for k_idx < n {
		lct_bound := lct[tree.lct_ord[k_idx]]
		// Insert all tasks with lct == lct_bound into Omega
		for k_idx < n && lct[tree.lct_ord[k_idx]] == lct_bound {
			t := int(tree.lct_ord[k_idx])
			in_omega[t] = true
			e := i64(dur[t]) * i64(dem[t])
			env := cap * i64(est[t]) + e
			theta_set_leaf(tree, int(tree.task_pos[t]), e, env)
			k_idx += 1
		}

		// 1. Overload check on Omega
		if tree.nodes[1].env > cap * i64(lct_bound) {
			stats.overload_fails += 1
			return false, false
		}

		if k_idx >= n {
			break
		}

		// 2. Test tasks i outside Omega (lct[i] > lct_bound)
		for idx := k_idx; idx < n; idx += 1 {
			ti := int(tree.lct_ord[idx])
			ei := i64(dur[ti]) * i64(dem[ti])
			pos_i := int(tree.task_pos[ti])
			theta_set_leaf(tree, pos_i, ei, cap * i64(est[ti]) + ei)
			env_with_i := tree.nodes[1].env
			theta_set_leaf(tree, pos_i, 0, NEG_INF)

			if env_with_i > cap * i64(lct_bound) {
				// Compute tightest energy update over subsets S' in Omega with est[s] <= est[ti]
				// Scan est_ord from right to left accumulating E_s of tasks in Omega
				di := i64(dem[ti])
				sum_omega := i64(0)
				for pos := n - 1; pos >= 0; pos -= 1 {
					tk := int(tree.est_ord[pos])
					if !in_omega[tk] {
						continue
					}
					sum_omega += i64(dur[tk]) * i64(dem[tk])
					es := i64(est[tk])
					if es <= i64(est[ti]) {
						// Check if subset starting at es collides with ti
						if cap * es + sum_omega + ei > cap * i64(lct_bound) {
							rem_cap := (cap - di) * (i64(lct_bound) - es)
							if sum_omega > rem_cap {
								cand := es + ceil_div_pos(sum_omega - rem_cap, di)
								if cand > i64(new_est[ti]) {
									new_est[ti] = i32(cand)
								}
							}
						}
					}
				}
			}
		}
	}

	changed = false
	for i := 0; i < n; i += 1 {
		if new_est[i] > est[i] {
			est[i] = new_est[i]
			stats.ef_pushes += 1
			changed = true
		}
		if est[i] + dur[i] > lct[i] {
			return false, changed
		}
	}
	return true, changed
}

propagate_edge_finding :: proc "contextless" (
	prob: ^SchedProblem,
	st: ^SchedState,
	tree: ^ThetaTree,
	stats: ^SchedStats,
) -> (ok: bool, changed: bool) {
	n := int(prob.n_tasks)
	cap := i64(prob.capacity)
	dur: [MAX_TASKS]i32
	dem: [MAX_TASKS]i32
	for i := 0; i < n; i += 1 {
		dur[i] = prob.tasks[i].dur
		dem[i] = prob.tasks[i].demand
	}

	ok1, ch1 := edge_finding_pass(n, cap, &st.est, &st.lct, &dur, &dem, tree, stats)
	if !ok1 {
		return false, ch1
	}

	// Symmetric backward pass via time reversal around horizon
	h := prob.horizon
	rev_est: [MAX_TASKS]i32
	rev_lct: [MAX_TASKS]i32
	for i := 0; i < n; i += 1 {
		rev_est[i] = h - st.lct[i]
		rev_lct[i] = h - st.est[i]
	}
	ok2, ch2 := edge_finding_pass(n, cap, &rev_est, &rev_lct, &dur, &dem, tree, stats)
	if !ok2 {
		return false, ch1 || ch2
	}
	if ch2 {
		for i := 0; i < n; i += 1 {
			nl := h - rev_est[i]
			if nl < st.lct[i] {
				st.lct[i] = nl
			}
		}
	}
	return true, ch1 || ch2
}
