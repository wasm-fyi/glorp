package main

g_graph: DirGraph
g_ws: EadesWorkspace

@(export)
benchmark :: proc "c" () -> u64 {
	acc: u64 = 14695981039346656037

	configs := [6][4]u64{
		{128, 4, 25, 0x123456789abcdef0},
		{256, 5, 35, 0x23456789abcdef01},
		{384, 6, 40, 0x3456789abcdef012},
		{512, 5, 30, 0x456789abcdef0123},
		{640, 6, 45, 0x56789abcdef01234},
		{768, 7, 38, 0x6789abcdef012345},
	}

	for c in 0 ..< 6 {
		n := i32(configs[c][0])
		deg := i32(configs[c][1])
		back_pct := i32(configs[c][2])
		seed := configs[c][3]

		build_dependency_digraph(&g_graph, n, deg, back_pct, seed)
		res := solve_eades_fas(&g_graph, &g_ws)
		if !res.dag_valid {
			return 0xDEAD0001
		}

		acc = fnv_mix_u64(acc, u64(res.fas_edges))
		acc = fnv_mix_u64(acc, u64(res.fas_weight))
		acc = fnv_mix_u64(acc, u64(res.total_edges))
		acc = fnv_mix_u64(acc, res.digest)
	}

	return acc
}
