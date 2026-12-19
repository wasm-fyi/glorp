package main

MAX_U :: 1024
MAX_V :: 1024
MAX_E :: 32768

BipartiteGraph :: struct {
	n_u:     i32,
	n_v:     i32,
	n_e:     i32,
	offsets: [MAX_U + 1]i32,
	edges:   [MAX_E]i32,
}

Rng64 :: struct {
	state: u64,
}

rng_init :: proc "contextless" (seed: u64) -> Rng64 {
	s := seed
	if s == 0 {
		s = 0x9E3779B97F4A7C15
	}
	return Rng64{state = s}
}

rng_next :: proc "contextless" (r: ^Rng64) -> u64 {
	x := r.state
	x ~= x << 13
	x ~= x >> 7
	x ~= x << 17
	r.state = x
	return x
}

rng_bounded :: proc "contextless" (r: ^Rng64, bound: u32) -> i32 {
	v := u32(rng_next(r) >> 32)
	return i32((u64(v) * u64(bound)) >> 32)
}

// Temporary edge list buffer for CSR construction (static, zero heap).
g_raw_u: [MAX_E]i32
g_raw_v: [MAX_E]i32
g_deg:   [MAX_U]i32
g_cur:   [MAX_U]i32
g_seen:  [MAX_V]i32

graph_build_from_raw :: proc "contextless" (g: ^BipartiteGraph, n_u: i32, n_v: i32, m: i32) {
	g.n_u = n_u
	g.n_v = n_v

	for u: i32 = 0; u < n_u; u += 1 {
		g_deg[u] = 0
	}
	for i: i32 = 0; i < m; i += 1 {
		g_deg[g_raw_u[i]] += 1
	}

	sum: i32 = 0
	for u: i32 = 0; u < n_u; u += 1 {
		g.offsets[u] = sum
		g_cur[u] = sum
		sum += g_deg[u]
	}
	g.offsets[n_u] = sum
	g.n_e = sum

	for i: i32 = 0; i < m; i += 1 {
		u := g_raw_u[i]
		pos := g_cur[u]
		g.edges[pos] = g_raw_v[i]
		g_cur[u] = pos + 1
	}
}

// 1. Sparse uniform random bipartite graph with average degree avg_deg.
gen_sparse_random :: proc "contextless" (g: ^BipartiteGraph, n_u: i32, n_v: i32, avg_deg: i32, seed: u64) {
	rng := rng_init(seed)
	for v: i32 = 0; v < n_v; v += 1 {
		g_seen[v] = -1
	}

	m: i32 = 0
	for u: i32 = 0; u < n_u; u += 1 {
		deg := avg_deg + (rng_bounded(&rng, 5) - 2)
		if deg < 1 {
			deg = 1
		}
		for k: i32 = 0; k < deg && m < MAX_E; k += 1 {
			v := rng_bounded(&rng, u32(n_v))
			if g_seen[v] != u {
				g_seen[v] = u
				g_raw_u[m] = u
				g_raw_v[m] = v
				m += 1
			}
		}
	}
	graph_build_from_raw(g, n_u, n_v, m)
}

// 2. Power-law / hub-skewed bipartite graph with Hall bottlenecks.
gen_skewed_hubs :: proc "contextless" (g: ^BipartiteGraph, n_u: i32, n_v: i32, seed: u64) {
	rng := rng_init(seed)
	for v: i32 = 0; v < n_v; v += 1 {
		g_seen[v] = -1
	}

	m: i32 = 0
	n_hubs := n_v / 12
	if n_hubs < 4 {
		n_hubs = 4
	}
	for u: i32 = 0; u < n_u; u += 1 {
		// 35% of U vertices connect mostly into a small hub pool (creates bottlenecks)
		if u % 3 == 0 {
			deg := 2 + rng_bounded(&rng, 4)
			for k: i32 = 0; k < deg && m < MAX_E; k += 1 {
				v := rng_bounded(&rng, u32(n_hubs))
				if g_seen[v] != u {
					g_seen[v] = u
					g_raw_u[m] = u
					g_raw_v[m] = v
					m += 1
				}
			}
		} else {
			deg := 3 + rng_bounded(&rng, 6)
			for k: i32 = 0; k < deg && m < MAX_E; k += 1 {
				v: i32
				if (rng_next(&rng) & 3) == 0 {
					v = rng_bounded(&rng, u32(n_hubs))
				} else {
					v = rng_bounded(&rng, u32(n_v))
				}
				if g_seen[v] != u {
					g_seen[v] = u
					g_raw_u[m] = u
					g_raw_v[m] = v
					m += 1
				}
			}
		}
	}
	graph_build_from_raw(g, n_u, n_v, m)
}

// 3. K-regular bipartite expander formed by k random permutations (guaranteed perfect matching).
gen_k_regular_expander :: proc "contextless" (g: ^BipartiteGraph, n: i32, k: i32, seed: u64) {
	rng := rng_init(seed)
	perm: [MAX_V]i32

	for v: i32 = 0; v < n; v += 1 {
		g_seen[v] = -1
	}

	// Build k permutations first, deduplicating edges into CSR.
	m: i32 = 0
	for layer: i32 = 0; layer < k; layer += 1 {
		for i: i32 = 0; i < n; i += 1 {
			perm[i] = i
		}
		for i := n - 1; i > 0; i -= 1 {
			j := rng_bounded(&rng, u32(i + 1))
			perm[i], perm[j] = perm[j], perm[i]
		}
		for u: i32 = 0; u < n && m < MAX_E; u += 1 {
			v := perm[u]
			// Check if edge (u, v) already recorded for u in earlier layers
			dup := false
			for idx: i32 = 0; idx < m; idx += 1 {
				if g_raw_u[idx] == u && g_raw_v[idx] == v {
					dup = true
					break
				}
			}
			if !dup {
				g_raw_u[m] = u
				g_raw_v[m] = v
				m += 1
			}
		}
	}
	graph_build_from_raw(g, n, n, m)
}

// 4. Multi-cluster block-diagonal with sparse inter-block bridges + hard augmenting paths.
gen_clustered_bridges :: proc "contextless" (g: ^BipartiteGraph, n_u: i32, n_v: i32, clusters: i32, seed: u64) {
	rng := rng_init(seed)
	for v: i32 = 0; v < n_v; v += 1 {
		g_seen[v] = -1
	}

	cu := n_u / clusters
	cv := n_v / clusters
	m: i32 = 0

	for u: i32 = 0; u < n_u; u += 1 {
		c := u / cu
		if c >= clusters {
			c = clusters - 1
		}
		v_base := c * cv
		v_len := cv
		if c == clusters - 1 {
			v_len = n_v - v_base
		}

		// Local cluster edges
		local_deg := 4 + rng_bounded(&rng, 4)
		for k: i32 = 0; k < local_deg && m < MAX_E; k += 1 {
			v := v_base + rng_bounded(&rng, u32(v_len))
			if g_seen[v] != u {
				g_seen[v] = u
				g_raw_u[m] = u
				g_raw_v[m] = v
				m += 1
			}
		}
		// Sparse bridge edge to adjacent cluster
		if (rng_next(&rng) & 7) == 0 && m < MAX_E {
			next_c := (c + 1) % clusters
			nv_base := next_c * cv
			nv_len := cv
			if next_c == clusters - 1 {
				nv_len = n_v - nv_base
			}
			v := nv_base + rng_bounded(&rng, u32(nv_len))
			if g_seen[v] != u {
				g_seen[v] = u
				g_raw_u[m] = u
				g_raw_v[m] = v
				m += 1
			}
		}
	}
	graph_build_from_raw(g, n_u, n_v, m)
}
