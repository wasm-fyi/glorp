package main

Exchange_State :: struct {
	queue:       [MAX_E]u16,
	parent:      [MAX_E]i16,
	dist:        [MAX_E]i16,
	visited:     [MAX_E]bool,
	in_S:        [MAX_E]bool,
	in_T:        [MAX_E]bool,
	color_used:  [MAX_COLORS]u16,
	// Color-group flat buckets for edges currently in I
	color_head:  [MAX_COLORS]i16,
	color_next:  [MAX_E]i16,
	// Compact list of unvisited non-S, non-I edges for fast M1 exchange scans
	cand_edges:  [MAX_E]u16,
}

g_exch: Exchange_State
g_greedy_dsu: DSU

run_greedy_baseline :: proc "contextless" (inst: ^Matroid_Instance) -> u32 {
	dsu_init(&g_greedy_dsu, inst.num_v)
	for c: u32 = 0; c < inst.num_colors; c += 1 {
		g_exch.color_used[c] = 0
	}
	count: u32 = 0
	for eid: u32 = 0; eid < inst.num_e; eid += 1 {
		e := inst.edges[eid]
		if g_exch.color_used[e.color] >= inst.color_cap[e.color] {
			continue
		}
		if dsu_find(&g_greedy_dsu, e.u) != dsu_find(&g_greedy_dsu, e.v) {
			dsu_union(&g_greedy_dsu, e.u, e.v)
			g_exch.color_used[e.color] += 1
			count += 1
		}
	}
	return count
}

edmonds_matroid_intersection :: proc "contextless" (inst: ^Matroid_Instance, res: ^Intersect_Result) {
	m := inst.num_e
	k := inst.num_colors

	res.greedy_card = run_greedy_baseline(inst)
	res.card = 0
	res.aug_rounds = 0
	res.max_aug_len = 0
	res.total_cost = 0
	res.verified = false
	for eid: u32 = 0; eid < m; eid += 1 {
		res.in_I[eid] = false
		res.reachable_R[eid] = false
	}

	for {
		// 1. Rebuild rooted forest on (V, I) and color-group flats for I
		build_rooted_forest(inst, &res.in_I)
		for c: u32 = 0; c < k; c += 1 {
			g_exch.color_used[c] = 0
			g_exch.color_head[c] = -1
		}
		for eid: u32 = 0; eid < m; eid += 1 {
			g_exch.visited[eid] = false
			g_exch.parent[eid] = -1
			g_exch.dist[eid] = -1
			g_exch.in_S[eid] = false
			g_exch.in_T[eid] = false
			if res.in_I[eid] {
				c := inst.edges[eid].color
				g_exch.color_used[c] += 1
				g_exch.color_next[eid] = g_exch.color_head[c]
				g_exch.color_head[c] = i16(eid)
			}
		}

		// 2. Partition E \ I into S (graphic free), T (partition free), and candidates
		q_head: u32 = 0
		q_tail: u32 = 0
		cand_len: u32 = 0
		direct_hit: i32 = -1

		for eid: u32 = 0; eid < m; eid += 1 {
			if res.in_I[eid] {
				continue
			}
			e := inst.edges[eid]
			can_m1 := g_forest.comp[e.u] != g_forest.comp[e.v]
			can_m2 := g_exch.color_used[e.color] < inst.color_cap[e.color]
			g_exch.in_S[eid] = can_m1
			g_exch.in_T[eid] = can_m2

			if can_m1 && can_m2 && direct_hit == -1 {
				direct_hit = i32(eid)
			}
			if can_m1 {
				g_exch.visited[eid] = true
				g_exch.dist[eid] = 0
				g_exch.queue[q_tail] = u16(eid)
				q_tail += 1
			} else {
				g_exch.cand_edges[cand_len] = u16(eid)
				cand_len += 1
			}
		}

		if direct_hit != -1 {
			res.in_I[direct_hit] = true
			res.card += 1
			res.aug_rounds += 1
			if res.max_aug_len < 1 {
				res.max_aug_len = 1
			}
			continue
		}

		// 3. BFS in the exchange graph D(I) from S to T
		target_eid: i32 = -1
		for q_head < q_tail {
			x := g_exch.queue[q_head]
			q_head += 1

			if !res.in_I[x] {
				if g_exch.in_T[x] {
					target_eid = i32(x)
					break
				}
				// M2 exchange: x in (E \ I) \ T -> f in I of same color
				c := inst.edges[x].color
				it := g_exch.color_head[c]
				for it != -1 {
					f := u16(it)
					if !g_exch.visited[f] {
						g_exch.visited[f] = true
						g_exch.parent[f] = i16(x)
						g_exch.dist[f] = g_exch.dist[x] + 1
						g_exch.queue[q_tail] = f
						q_tail += 1
					}
					it = g_exch.color_next[it]
				}
			} else {
				// M1 exchange: x in I -> e in (E \ I) \ S with x on fundamental cycle of e
				i: u32 = 0
				for i < cand_len {
					e_id := g_exch.cand_edges[i]
					if g_exch.visited[e_id] {
						cand_len -= 1
						g_exch.cand_edges[i] = g_exch.cand_edges[cand_len]
						continue
					}
					ed := inst.edges[e_id]
					if edge_on_cycle(x, ed.u, ed.v) {
						g_exch.visited[e_id] = true
						g_exch.parent[e_id] = i16(x)
						g_exch.dist[e_id] = g_exch.dist[x] + 1
						g_exch.queue[q_tail] = e_id
						q_tail += 1
						cand_len -= 1
						g_exch.cand_edges[i] = g_exch.cand_edges[cand_len]
						continue
					}
					i += 1
				}
			}
		}

		if target_eid == -1 {
			// Optimal! Record reachable set R = visited for minimax dual certification
			for eid: u32 = 0; eid < m; eid += 1 {
				res.reachable_R[eid] = g_exch.visited[eid]
			}
			break
		}

		// 4. Augment along shortest S-T path (symmetric difference)
		path_len: u32 = 0
		cur := i16(target_eid)
		for cur != -1 {
			res.in_I[cur] = !res.in_I[cur]
			path_len += 1
			cur = g_exch.parent[cur]
		}
		res.card += 1
		res.aug_rounds += 1
		if path_len > res.max_aug_len {
			res.max_aug_len = path_len
		}
	}

	cost_sum: i64 = 0
	for eid: u32 = 0; eid < m; eid += 1 {
		if res.in_I[eid] {
			cost_sum += i64(inst.edges[eid].cost)
		}
	}
	res.total_cost = cost_sum
}
