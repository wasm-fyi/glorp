package main

g_graph: FlowGraph
g_ws: GomoryHuWorkspace

fnv1a64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h
	w := v
	for _ in 0 ..< 8 {
		x = (x ~ (w & 0xFF)) * 1099511628211
		w >>= 8
	}
	return x
}

sort_tree_edges :: proc "contextless" (edges: []TreeEdge) {
	m := len(edges)
	for i := 1; i < m; i += 1 {
		key := edges[i]
		j := i - 1
		for j >= 0 && (edges[j].u > key.u || (edges[j].u == key.u && edges[j].v > key.v)) {
			edges[j + 1] = edges[j]
			j -= 1
		}
		edges[j + 1] = key
	}
}

run_and_verify_case :: proc "contextless" (
	tag: u64,
	verify_all_pairs: bool,
	verify_sample_pairs: int,
	h_in: u64,
) -> (u64, bool) {
	n := g_graph.n
	num_edges := build_gomory_hu_tree(&g_graph, &g_ws)
	if num_edges != n - 1 {
		return 0xDEAD1000 | tag, false
	}

	compute_all_pairs_tree_cuts(n, num_edges, &g_ws)

	// Ensure tree is connected (every off-diagonal cut_mat entry >= 0)
	for u := 0; u < n; u += 1 {
		for v := 0; v < n; v += 1 {
			if u != v && g_ws.cut_mat[u * n + v] < 0 {
				return 0xDEAD2000 | tag, false
			}
		}
	}

	if verify_all_pairs {
		for u := 0; u < n; u += 1 {
			for v := u + 1; v < n; v += 1 {
				exact := dinic_direct_min_cut(&g_ws.dinic, &g_graph, u, v)
				if exact != g_ws.cut_mat[u * n + v] {
					return 0xDEAD3000 | tag, false
				}
			}
		}
	} else if verify_sample_pairs > 0 {
		rng: u64 = 0x517CC1B727220A95 ~ tag
		for _ in 0 ..< verify_sample_pairs {
			u := int(splitmix64(&rng) % u64(n))
			v := int(splitmix64(&rng) % u64(n))
			if u == v {
				v = (u + 1) % n
			}
			exact := dinic_direct_min_cut(&g_ws.dinic, &g_graph, u, v)
			if exact != g_ws.cut_mat[u * n + v] {
				return 0xDEAD4000 | tag, false
			}
		}
	}

	// Canonicalize tree edges and hash tree + all-pairs cut matrix
	sort_tree_edges(g_ws.out_edges[:num_edges])
	h := h_in
	h = fnv1a64(h, u64(n))
	for i := 0; i < num_edges; i += 1 {
		e := g_ws.out_edges[i]
		packed := (u64(u32(e.u)) << 40) | (u64(u32(e.v)) << 16) | u64(u32(e.w))
		h = fnv1a64(h, packed)
	}
	for u := 0; u < n; u += 1 {
		for v := u + 1; v < n; v += 1 {
			h = fnv1a64(h, u64(u32(g_ws.cut_mat[u * n + v])))
		}
	}
	return h, true
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037
	ok: bool

	// 1. Known-answer 10-vertex graph: verify ALL 45 pairs against direct Dinic max-flow
	gen_known_10_graph(&g_graph)
	h, ok = run_and_verify_case(1, true, 0, h)
	if !ok {
		return h
	}

	// 2. 64-vertex 4-cluster bottleneck network: verify 24 pairs against direct Dinic
	gen_clustered_network(&g_graph, 0x123456789ABCDEF0)
	h, ok = run_and_verify_case(2, false, 24, h)
	if !ok {
		return h
	}

	// 3. 80-vertex weighted grid with chords: verify 16 pairs against direct Dinic
	gen_grid_with_chords(&g_graph, 0xFEDCBA9876543210)
	h, ok = run_and_verify_case(3, false, 16, h)
	if !ok {
		return h
	}

	// 4. 96-vertex hierarchical multi-ring backbone: verify 16 pairs against direct Dinic
	gen_hierarchical_ring(&g_graph, 0x0F1E2D3C4B5A6978)
	h, ok = run_and_verify_case(4, false, 16, h)
	if !ok {
		return h
	}

	return h
}
