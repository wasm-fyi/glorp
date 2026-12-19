package main

g_inst: Matroid_Instance
g_res:  Intersect_Result

@(export)
benchmark :: proc "c" () -> u64 {
	checksum := fnv1a64_init()

	total_card: u64 = 0
	total_greedy: u64 = 0
	total_aug_rounds: u64 = 0
	max_aug_len_seen: u32 = 0

	// 12 diverse graph + partition matroid instances
	for case_idx: u32 = 0; case_idx < 12; case_idx += 1 {
		seed := u64(0x4D4154524F494401) + u64(case_idx) * 0x9E3779B97F4A7C15
		kind := case_idx % 4
		switch kind {
		case 0:
			n := 48 + (case_idx / 4) * 24 // 48, 72, 96
			build_adversarial_cascade(&g_inst, n, seed)
		case 1:
			rows := 6 + (case_idx / 4) * 2 // 6x8, 8x10, 10x12
			cols := 8 + (case_idx / 4) * 2
			build_grid_rainbow(&g_inst, rows, cols, seed)
		case 2:
			n := 64 + (case_idx / 4) * 24 // 64, 88, 112
			m := n * 10
			k := 36 + (case_idx / 4) * 14
			build_partition_multigraph(&g_inst, n, m, k, seed)
		case 3:
			half_n := 28 + (case_idx / 4) * 14 // 56, 84, 112 vertices
			build_cluster_bottleneck(&g_inst, half_n, seed)
		}

		edmonds_matroid_intersection(&g_inst, &g_res)
		if !verify_intersection_solution(&g_inst, &g_res) {
			return 0xDEAD_4A70_0000_0000 | u64(case_idx)
		}

		// For adversarial cascade & grid rainbow, optimal rainbow spanning tree must have card == n - 1
		if kind == 0 || kind == 1 {
			if g_res.card != g_inst.num_v - 1 {
				return 0xDEAD_4A71_0000_0000 | u64(case_idx)
			}
		}

		total_card += u64(g_res.card)
		total_greedy += u64(g_res.greedy_card)
		total_aug_rounds += u64(g_res.aug_rounds)
		if g_res.max_aug_len > max_aug_len_seen {
			max_aug_len_seen = g_res.max_aug_len
		}

		checksum = fnv1a64_u64(checksum, u64(g_res.card))
		checksum = fnv1a64_u64(checksum, u64(g_res.greedy_card))
		checksum = fnv1a64_u64(checksum, u64(g_res.dual_r1))
		checksum = fnv1a64_u64(checksum, u64(g_res.dual_r2))
		checksum = fnv1a64_u64(checksum, u64(g_res.aug_rounds))
		checksum = fnv1a64_u64(checksum, u64(g_res.max_aug_len))
		checksum = fnv1a64_u64(checksum, u64(g_res.total_cost))

		for eid: u32 = 0; eid < g_inst.num_e; eid += 1 {
			if g_res.in_I[eid] {
				e := g_inst.edges[eid]
				packed := (u64(eid) << 32) | (u64(e.u) << 16) | u64(e.v)
				checksum = fnv1a64_u64(checksum, packed)
			}
		}
	}

	// Ensure Edmonds genuinely beat greedy on at least one adversarial case
	if total_card <= total_greedy || max_aug_len_seen < 3 {
		return 0xDEAD_4A72_0000_0001
	}

	checksum = fnv1a64_u64(checksum, total_card)
	checksum = fnv1a64_u64(checksum, total_aug_rounds)
	return checksum
}
