package main

g_graph: BoundedGraph
g_ws: BoundedWorkspace

@(export)
benchmark :: proc "c" () -> u64 {
	digest := u64(0xcbf29ce484222325)

	// 1. Analytical s-t bounded flow check (exact min=3, max=9)
	build_analytical_st_network(&g_graph)
	r0 := solve_bounded_st_flow(&g_graph, 0, 3, &g_ws)
	if !r0.feasible || !r0.valid || r0.min_flow != 3 || r0.max_flow != 9 {
		return 0xDEAD0001
	}
	digest = fnv1a64_u64(digest, u64(r0.min_flow))
	digest = fnv1a64_u64(digest, u64(r0.max_flow))
	digest = fnv1a64_u64(digest, r0.edge_hash)

	// 2. Infeasible bottleneck network must fail feasibility cleanly
	build_infeasible_network(&g_graph)
	r_inf := solve_bounded_st_flow(&g_graph, 0, 5, &g_ws)
	if r_inf.feasible {
		return 0xDEAD0002
	}
	digest = fnv1a64_u64(digest, 0x494E4645)

	// 3. Feasible circulation on 128-node cyclic network
	build_feasible_circulation_network(&g_graph, 128, 0x1F2E3D4C5A6B7C8D)
	rc := solve_circulation(&g_graph, &g_ws)
	if !rc.feasible || !rc.valid {
		return 0xDEAD0003
	}
	digest = fnv1a64_u64(digest, rc.edge_hash)

	// 4. 10x12 = 122-node layered bounded transit network (min & max s-t flow)
	build_layered_bounded_network(&g_graph, 10, 12, 0xCAFEBABE13370001)
	r1 := solve_bounded_st_flow(&g_graph, 0, g_graph.n - 1, &g_ws)
	if !r1.feasible || !r1.valid {
		return 0xDEAD0004
	}
	digest = fnv1a64_u64(digest, u64(r1.min_flow))
	digest = fnv1a64_u64(digest, u64(r1.max_flow))
	digest = fnv1a64_u64(digest, r1.edge_hash)

	// 5. 14x16 = 226-node layered bounded transit network (min & max s-t flow)
	build_layered_bounded_network(&g_graph, 14, 16, 0x9E3779B97F4A7C15)
	r2 := solve_bounded_st_flow(&g_graph, 0, g_graph.n - 1, &g_ws)
	if !r2.feasible || !r2.valid {
		return 0xDEAD0005
	}
	digest = fnv1a64_u64(digest, u64(r2.min_flow))
	digest = fnv1a64_u64(digest, u64(r2.max_flow))
	digest = fnv1a64_u64(digest, r2.edge_hash)

	return digest
}
