package main

import "core:simd"

EdgePair :: struct {
	u: i32,
	v: i32,
}

g_graph: GraphCSR
g_ws: BitBfsWorkspace
g_edges: [MAX_EDGES]EdgePair

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9E3779B97F4A7C15
	z := state^
	z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ~ (z >> 27)) * 0x94D049BB133111EB
	return z ~ (z >> 31)
}

fnv1a64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h
	w := v
	for _ in 0 ..< 8 {
		x = (x ~ (w & 0xFF)) * 1099511628211
		w >>= 8
	}
	return x
}

build_csr_from_edges :: proc "contextless" (g: ^GraphCSR, n: int, edges: []EdgePair) {
	g.n = n
	for i := 0; i <= n; i += 1 {
		g.row_ptr[i] = 0
	}
	for i := 0; i < n; i += 1 {
		g.deg[i] = 0
	}
	for i := 0; i < len(edges); i += 1 {
		u := edges[i].u
		v := edges[i].v
		if u != v && u >= 0 && v >= 0 && int(u) < n && int(v) < n {
			g.deg[u] += 1
			g.deg[v] += 1
		}
	}
	offset: i32 = 0
	for i := 0; i < n; i += 1 {
		g.row_ptr[i] = offset
		offset += g.deg[i]
	}
	g.row_ptr[n] = offset
	g.m = int(offset)

	cursor: [MAX_VERTS]i32
	for i := 0; i < n; i += 1 {
		cursor[i] = g.row_ptr[i]
	}
	for i := 0; i < len(edges); i += 1 {
		u := edges[i].u
		v := edges[i].v
		if u != v && u >= 0 && v >= 0 && int(u) < n && int(v) < n {
			g.col_idx[cursor[u]] = v
			cursor[u] += 1
			g.col_idx[cursor[v]] = u
			cursor[v] += 1
		}
	}
}

// Builds a disconnected multi-component graph:
// - Giant Watts-Strogatz + preferential hub component
// - Disconnected medium cycle-chord component
// - Small cliques and isolated pairs/singletons
gen_disconnected_graph :: proc "contextless" (n: int, seed_in: u64) -> int {
	rng := seed_in
	ecnt := 0

	add_edge :: proc "contextless" (edges: []EdgePair, ecnt: ^int, u: int, v: int) {
		if ecnt^ < MAX_EDGES && u != v {
			edges[ecnt^] = EdgePair{i32(u), i32(v)}
			ecnt^ += 1
		}
	}

	// Component 0: [0 .. n*3/4) - small-world ring + random shortcuts
	c0 := (n * 3) / 4
	for i := 0; i < c0; i += 1 {
		add_edge(g_edges[:], &ecnt, i, (i + 1) % c0)
		add_edge(g_edges[:], &ecnt, i, (i + 2) % c0)
		if (splitmix64(&rng) % 100) < 35 {
			j := int(splitmix64(&rng) % u64(c0))
			add_edge(g_edges[:], &ecnt, i, j)
		}
	}

	// Component 1: [c0 .. c1) - dense bridged ladder
	c1 := c0 + (n - c0) / 2
	c1_len := c1 - c0
	if c1_len >= 4 {
		for i := 0; i < c1_len; i += 1 {
			add_edge(g_edges[:], &ecnt, c0 + i, c0 + ((i + 1) % c1_len))
			if i + 3 < c1_len && (i % 3 == 0) {
				add_edge(g_edges[:], &ecnt, c0 + i, c0 + i + 3)
			}
		}
	}

	// Component 2: small cliques + 2 isolated vertices at the tail
	rem_start := c1
	rem_end := n - 2
	for base := rem_start; base + 4 <= rem_end; base += 5 {
		lim := base + 5
		if lim > rem_end {
			lim = rem_end
		}
		for a := base; a < lim; a += 1 {
			for b := a + 1; b < lim; b += 1 {
				add_edge(g_edges[:], &ecnt, a, b)
			}
		}
	}
	// Last 2 vertices remain completely isolated (centrality = 0)
	return ecnt
}

quantize_centralities :: proc "contextless" (h_in: u64, c: []f32) -> u64 {
	h := h_in
	n := len(c)
	scale := F32x4{10000.0, 10000.0, 10000.0, 10000.0}
	i := 0
	for ; i + 4 <= n; i += 4 {
		v := F32x4{c[i], c[i + 1], c[i + 2], c[i + 3]} * scale
		arr := simd.to_array(v)
		for lane := 0; lane < 4; lane += 1 {
			q := i32(arr[lane] + 0.5)
			h = fnv1a64(h, u64(u32(q)))
		}
	}
	for ; i < n; i += 1 {
		q := i32(c[i] * 10000.0 + 0.5)
		h = fnv1a64(h, u64(u32(q)))
	}
	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037

	// 1. Small disconnected graph (N=64): exact 128-source bit-BFS vs scalar BFS verification
	ec0 := gen_disconnected_graph(64, 0x1122334455667788)
	build_csr_from_edges(&g_graph, 64, g_edges[:ec0])
	compute_exact_harmonic(&g_graph, &g_ws)

	for v := 0; v < 64; v += 1 {
		ref := scalar_harmonic_single(&g_graph, i32(v))
		diff := g_ws.centrality[v] - ref
		if diff < 0 {
			diff = -diff
		}
		if diff > 1e-3 {
			return 0xDEAD0001 | u64(v << 8)
		}
	}
	// Isolated tail vertices must have exact 0 centrality
	if g_ws.centrality[62] != 0.0 || g_ws.centrality[63] != 0.0 {
		return 0xDEAD0002
	}
	h = quantize_centralities(h, g_ws.centrality[:64])

	// 2. Medium disconnected graph (N=256): exact 2x128-source bit-parallel sweeps
	ec1 := gen_disconnected_graph(256, 0xCAFEBABEDEADBEEF)
	build_csr_from_edges(&g_graph, 256, g_edges[:ec1])
	compute_exact_harmonic(&g_graph, &g_ws)
	h = quantize_centralities(h, g_ws.centrality[:256])

	// Find top-3 most central vertices in N=256 graph
	for rank := 0; rank < 3; rank += 1 {
		best_v := 0
		best_c: f32 = -1.0
		for v := 0; v < 256; v += 1 {
			if g_ws.centrality[v] > best_c {
				best_c = g_ws.centrality[v]
				best_v = v
			}
		}
		h = fnv1a64(h, u64(best_v))
		g_ws.centrality[best_v] = -2.0
	}

	// 3. Large disconnected graph (N=512): 128-pivot sampled bit-parallel sweep
	ec2 := gen_disconnected_graph(512, 0x9988776655443322)
	build_csr_from_edges(&g_graph, 512, g_edges[:ec2])
	compute_pivot_harmonic(&g_graph, &g_ws, 0xABCDEF0123456789, 128)
	h = quantize_centralities(h, g_ws.centrality[:512])

	return h
}
