package main

g_abs_gscore: [MAX_PORTALS]i32
g_abs_parent: [MAX_PORTALS]i32
g_abs_stamp:  [MAX_PORTALS]u32
g_abs_epoch:  u32 = 1

g_portal_seq:   [MAX_PORTALS]i32
g_local_path:   [4096]i32
g_full_path:    [8192]i32

next_abs_epoch :: proc "contextless" () -> u32 {
	g_abs_epoch += 1
	if g_abs_epoch == 0 {
		for i in 0 ..< MAX_PORTALS {
			g_abs_stamp[i] = 0
		}
		g_abs_epoch = 1
	}
	return g_abs_epoch
}

// Inserts temporary start/goal portal nodes and links them to reachable portals in their clusters.
insert_start_goal :: proc "contextless" (
	m: ^GridMap,
	g: ^AbstractGraph,
	sx, sy, gx, gy: i32,
) -> (i32, i32) {
	// Reset temporary edge heads on base portals
	for i in 0 ..< g.base_portals {
		g.portals[i].tmp_first = -1
	}
	g.num_portals = g.base_portals
	g.num_edges = g.base_edges

	s_cid := cluster_of(sx, sy)
	g_cid := cluster_of(gx, gy)

	s_pid := g.num_portals
	g.num_portals += 1
	g.portals[s_pid] = Portal{x = sx, y = sy, cluster_id = s_cid, level = 1, first_edge = -1, tmp_first = -1}

	g_pid := g.num_portals
	g.num_portals += 1
	g.portals[g_pid] = Portal{x = gx, y = gy, cluster_id = g_cid, level = 1, first_edge = -1, tmp_first = -1}

	// Connect start to all reachable portals in s_cid
	s_min_x, s_min_y, s_max_x, s_max_y := cluster_bounds(s_cid)
	for i in 0 ..< g.cluster_counts[s_cid] {
		pid := g.cluster_portals[s_cid][i]
		c := bounded_astar(m, sx, sy, g.portals[pid].x, g.portals[pid].y, s_min_x, s_min_y, s_max_x, s_max_y, nil, nil)
		if c >= 0 {
			add_edge(g, s_pid, pid, c, 1, true)
		}
	}

	// Connect portals in g_cid to goal (forward directed edge pid -> g_pid)
	g_min_x, g_min_y, g_max_x, g_max_y := cluster_bounds(g_cid)
	for i in 0 ..< g.cluster_counts[g_cid] {
		pid := g.cluster_portals[g_cid][i]
		c := bounded_astar(m, g.portals[pid].x, g.portals[pid].y, gx, gy, g_min_x, g_min_y, g_max_x, g_max_y, nil, nil)
		if c >= 0 {
			add_edge(g, pid, g_pid, c, 1, true)
		}
	}

	// If in the same cluster, also check direct local path
	if s_cid == g_cid {
		c := bounded_astar(m, sx, sy, gx, gy, s_min_x, s_min_y, s_max_x, s_max_y, nil, nil)
		if c >= 0 {
			add_edge(g, s_pid, g_pid, c, 1, true)
		}
	}

	return s_pid, g_pid
}

// Runs hierarchical A* on the abstract portal graph, then refines into a verified grid path.
hpa_query :: proc "contextless" (
	m: ^GridMap,
	g: ^AbstractGraph,
	sx, sy, gx, gy: i32,
) -> (total_cost: i32, path_len: i32, abs_steps: i32) {
	if m.cost[sy * MAP_W + sx] == 0 || m.cost[gy * MAP_W + gx] == 0 {
		return -1, 0, 0
	}
	if sx == gx && sy == gy {
		return 0, 1, 0
	}

	s_pid, g_pid := insert_start_goal(m, g, sx, sy, gx, gy)

	ep := next_abs_epoch()
	heap_clear(&g_heap)
	g_abs_stamp[s_pid] = ep
	g_abs_gscore[s_pid] = 0
	g_abs_parent[s_pid] = -1
	heap_push(&g_heap, s_pid, octile_h(sx, sy, gx, gy))

	found := false
	for {
		item, ok := heap_pop(&g_heap)
		if !ok do break
		u := item.node
		if u == g_pid {
			found = true
			break
		}
		ug := g_abs_gscore[u]
		up := g.portals[u]
		if item.f > ug + octile_h(up.x, up.y, gx, gy) do continue

		// Traverse permanent edges then temporary edges
		for pass in 0 ..< 2 {
			eid := pass == 0 ? up.first_edge : up.tmp_first
			for eid != -1 {
				e := g.edges[eid]
				v := e.to
				ng := ug + e.cost
				if g_abs_stamp[v] != ep || ng < g_abs_gscore[v] {
					g_abs_stamp[v] = ep
					g_abs_gscore[v] = ng
					g_abs_parent[v] = u
					vp := g.portals[v]
					heap_push(&g_heap, v, ng + octile_h(vp.x, vp.y, gx, gy))
				}
				eid = e.next
			}
		}
	}

	if !found do return -1, 0, 0

	// Reconstruct abstract portal sequence
	seq_len: i32 = 0
	cur := g_pid
	for cur != -1 && seq_len < MAX_PORTALS {
		g_portal_seq[seq_len] = cur
		seq_len += 1
		cur = g_abs_parent[cur]
	}
	for i in 0 ..< (seq_len >> 1) {
		tmp := g_portal_seq[i]
		g_portal_seq[i] = g_portal_seq[seq_len - 1 - i]
		g_portal_seq[seq_len - 1 - i] = tmp
	}

	// Refine intra-cluster legs into concrete grid cells & compute exact refined cost
	refined_cost: i32 = 0
	full_len: i32 = 0
	for i in 0 ..< seq_len - 1 {
		p0 := g.portals[g_portal_seq[i]]
		p1 := g.portals[g_portal_seq[i + 1]]

		if p0.cluster_id == p1.cluster_id {
			min_x, min_y, max_x, max_y := cluster_bounds(p0.cluster_id)
			seg_len: i32 = 0
			seg_cost := bounded_astar(
				m,
				p0.x, p0.y, p1.x, p1.y,
				min_x, min_y, max_x, max_y,
				&g_local_path, &seg_len,
			)
			if seg_cost < 0 do return -1, 0, 0
			refined_cost += seg_cost
			start_j: i32 = (full_len == 0) ? 0 : 1
			for j := start_j; j < seg_len; j += 1 {
				if full_len < 8192 {
					g_full_path[full_len] = g_local_path[j]
					full_len += 1
				}
			}
		} else {
			// Inter-cluster 1-cell transition across border
			step_c := (i32(m.cost[p0.y * MAP_W + p0.x]) + i32(m.cost[p1.y * MAP_W + p1.x])) / 2
			refined_cost += step_c
			if full_len == 0 {
				g_full_path[full_len] = p0.y * MAP_W + p0.x
				full_len += 1
			}
			if full_len < 8192 {
				g_full_path[full_len] = p1.y * MAP_W + p1.x
				full_len += 1
			}
		}
	}

	// Verify continuous 8-connectivity and walkability of the entire refined path
	for i in 0 ..< full_len {
		cell := g_full_path[i]
		if m.cost[cell] == 0 do return -1, 0, 0
		if i > 0 {
			prev := g_full_path[i - 1]
			dx := iabs((cell % MAP_W) - (prev % MAP_W))
			dy := iabs((cell / MAP_W) - (prev / MAP_W))
			if dx > 1 || dy > 1 || (dx == 0 && dy == 0) {
				return -1, 0, 0
			}
		}
	}

	return refined_cost, full_len, seq_len
}
