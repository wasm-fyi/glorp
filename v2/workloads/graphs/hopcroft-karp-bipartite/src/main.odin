package main

g_graph: BipartiteGraph
g_hk:    HopcroftKarpState

fnv_mix :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h ~ v
	x *= 1099511628211
	return x
}

hash_solution :: proc "contextless" (h: u64, g: ^BipartiteGraph, st: ^HopcroftKarpState, res: MatchResult, rep: VerifyReport) -> u64 {
	acc := h
	acc = fnv_mix(acc, u64(g.n_u))
	acc = fnv_mix(acc, u64(g.n_v))
	acc = fnv_mix(acc, u64(g.n_e))
	acc = fnv_mix(acc, u64(res.matching_size))
	acc = fnv_mix(acc, u64(res.phases))
	acc = fnv_mix(acc, u64(res.total_bfs_vis))
	acc = fnv_mix(acc, u64(res.total_dfs_vis))
	acc = fnv_mix(acc, u64(rep.cover_size))
	acc = fnv_mix(acc, u64(rep.mis_size))
	for u: i32 = 0; u < g.n_u; u += 1 {
		acc = fnv_mix(acc, u64(u32(st.pair_u[u] + 1)))
	}
	return acc
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 14695981039346656037

	// Case 1: Sparse uniform random bipartite graph (512 x 512, avg degree 5)
	gen_sparse_random(&g_graph, 512, 512, 5, 0xA11CE5001)
	res1 := hopcroft_karp_solve(&g_graph, &g_hk)
	rep1 := verify_optimal_matching(&g_graph, &g_hk, res1.matching_size)
	if !rep1.valid {
		return 0xDEAD0001
	}
	checksum = hash_solution(checksum, &g_graph, &g_hk, res1, rep1)

	// Case 2: Skewed degree / hub-bottleneck bipartite graph (640 x 480)
	gen_skewed_hubs(&g_graph, 640, 480, 0xB0B5EED002)
	res2 := hopcroft_karp_solve(&g_graph, &g_hk)
	rep2 := verify_optimal_matching(&g_graph, &g_hk, res2.matching_size)
	if !rep2.valid {
		return 0xDEAD0002
	}
	checksum = hash_solution(checksum, &g_graph, &g_hk, res2, rep2)

	// Case 3: 7-regular expander graph (512 x 512, must admit perfect matching of size 512)
	gen_k_regular_expander(&g_graph, 512, 7, 0xC0FFEED003)
	res3 := hopcroft_karp_solve(&g_graph, &g_hk)
	rep3 := verify_optimal_matching(&g_graph, &g_hk, res3.matching_size)
	if !rep3.valid || res3.matching_size != 512 {
		return 0xDEAD0003
	}
	checksum = hash_solution(checksum, &g_graph, &g_hk, res3, rep3)

	// Case 4: Multi-cluster block-diagonal with sparse inter-block bridges (768 x 768, 12 clusters)
	gen_clustered_bridges(&g_graph, 768, 768, 12, 0xD00DFEED04)
	res4 := hopcroft_karp_solve(&g_graph, &g_hk)
	rep4 := verify_optimal_matching(&g_graph, &g_hk, res4.matching_size)
	if !rep4.valid {
		return 0xDEAD0004
	}
	checksum = hash_solution(checksum, &g_graph, &g_hk, res4, rep4)

	// Case 5: Dense asymmetric rectangular bipartite graph (800 x 320)
	gen_sparse_random(&g_graph, 800, 320, 9, 0xE5EED005)
	res5 := hopcroft_karp_solve(&g_graph, &g_hk)
	rep5 := verify_optimal_matching(&g_graph, &g_hk, res5.matching_size)
	if !rep5.valid {
		return 0xDEAD0005
	}
	checksum = hash_solution(checksum, &g_graph, &g_hk, res5, rep5)

	return checksum
}
