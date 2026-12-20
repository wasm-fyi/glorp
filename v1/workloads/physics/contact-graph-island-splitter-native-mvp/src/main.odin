package main

g_graph: ContactGraph
g_ws: IslandWorkspace

fnv1a_u32 :: #force_inline proc "contextless" (h: u64, v: u32) -> u64 {
	res := h ~ u64(v)
	return res * 1099511628211
}

@(export)
benchmark :: proc "c" () -> u64 {
	init_contact_graph(&g_graph)

	h: u64 = 14695981039346656037
	total_islands: u32 = 0
	total_awake_islands: u32 = 0

	for frame := 0; frame < 16; frame += 1 {
		// Dynamically toggle cross-pile bridges & damp velocities so islands merge, split, and sleep
		for e := 720; e < N_EDGES; e += 1 {
			active := ((e + frame * 3) % 5) != 0
			g_graph.edge_active[e] = active ? 1 : 0
		}

		// Damp awake bodies, and apply a wake impulse on frame 9 to one sleeping pile
		for i := N_STATIC; i < N_BODIES; i += 1 {
			if g_graph.awake[i] != 0 {
				g_graph.vx[i] *= 0.84
				g_graph.vy[i] *= 0.84
				g_graph.vz[i] *= 0.84
				g_graph.wx[i] *= 0.82
				g_graph.wy[i] *= 0.82
				g_graph.wz[i] *= 0.82
			}
			if frame == 9 && i == N_STATIC + 3 {
				g_graph.vx[i] += 1.6
				g_graph.vy[i] += 2.1
				g_graph.awake[i] = 1
			}
		}

		update_body_sleep_simd(&g_graph)
		rebuild_adjacency(&g_graph)

		if !decompose_islands(&g_graph, &g_ws) {
			return 0xDEAD0001
		}

		total_islands += u32(g_ws.island_count)
		for isl := i32(0); isl < g_ws.island_count; isl += 1 {
			if g_ws.island_awake[isl] != 0 {
				total_awake_islands += 1
			}
			h = fnv1a_u32(h, u32(g_ws.island_body_count[isl]))
			h = fnv1a_u32(h, u32(g_ws.island_awake[isl]))
		}
	}

	for i := N_STATIC; i < N_BODIES; i += 1 {
		h = fnv1a_u32(h, u32(g_ws.body_island[i]))
	}
	for e := 0; e < N_EDGES; e += 1 {
		h = fnv1a_u32(h, u32(g_ws.edge_island[e]))
	}
	h = fnv1a_u32(h, total_islands)
	h = fnv1a_u32(h, total_awake_islands)
	return h
}
