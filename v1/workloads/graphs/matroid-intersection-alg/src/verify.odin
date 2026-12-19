package main

g_ver_dsu: DSU
g_ver_color_cnt: [MAX_COLORS]u16

verify_intersection_solution :: proc "contextless" (inst: ^Matroid_Instance, res: ^Intersect_Result) -> bool {
	// 1. Verify I is independent in M1 (acyclic forest) and M2 (color capacities respected)
	dsu_init(&g_ver_dsu, inst.num_v)
	for c: u32 = 0; c < inst.num_colors; c += 1 {
		g_ver_color_cnt[c] = 0
	}

	actual_card: u32 = 0
	for eid: u32 = 0; eid < inst.num_e; eid += 1 {
		if !res.in_I[eid] {
			continue
		}
		e := inst.edges[eid]
		if !dsu_union(&g_ver_dsu, e.u, e.v) {
			return false // Cycle detected in graphic matroid!
		}
		g_ver_color_cnt[e.color] += 1
		if g_ver_color_cnt[e.color] > inst.color_cap[e.color] {
			return false // Color capacity exceeded in partition matroid!
		}
		actual_card += 1
	}

	if actual_card != res.card {
		return false
	}
	if res.card < res.greedy_card {
		return false
	}

	// 2. Edmonds Minimax Dual Certification:
	//    r1(E \ R) + r2(R) == |I|
	dsu_init(&g_ver_dsu, inst.num_v)
	r1: u32 = 0
	for eid: u32 = 0; eid < inst.num_e; eid += 1 {
		if res.reachable_R[eid] {
			continue
		}
		e := inst.edges[eid]
		if dsu_union(&g_ver_dsu, e.u, e.v) {
			r1 += 1
		}
	}

	for c: u32 = 0; c < inst.num_colors; c += 1 {
		g_ver_color_cnt[c] = 0
	}
	for eid: u32 = 0; eid < inst.num_e; eid += 1 {
		if !res.reachable_R[eid] {
			continue
		}
		c := inst.edges[eid].color
		g_ver_color_cnt[c] += 1
	}
	r2: u32 = 0
	for c: u32 = 0; c < inst.num_colors; c += 1 {
		cnt := g_ver_color_cnt[c]
		cap := inst.color_cap[c]
		r2 += u32(cnt < cap ? cnt : cap)
	}

	res.dual_r1 = r1
	res.dual_r2 = r2
	if r1 + r2 != res.card {
		return false
	}

	res.verified = true
	return true
}
