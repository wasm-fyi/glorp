package main

VerifyReport :: struct {
	valid:      bool,
	cover_size: i32,
	mis_size:   i32,
}

g_vis_u: [MAX_U]u8
g_vis_v: [MAX_V]u8
g_cov_u: [MAX_U]u8
g_cov_v: [MAX_V]u8
g_vqueue: [MAX_U]i32

// Verify matching validity and mathematical optimality via Konig's theorem:
// Construct alternating-reachability sets (Z_U, Z_V) from unmatched U vertices.
// Then C = (U \ Z_U) union Z_V must be a valid vertex cover with |C| == |M|.
verify_optimal_matching :: proc "contextless" (
	g: ^BipartiteGraph,
	st: ^HopcroftKarpState,
	matching_size: i32,
) -> VerifyReport {
	if matching_size < 0 {
		return VerifyReport{valid = false}
	}

	// 1. Check bijection and edge membership
	for u: i32 = 0; u < g.n_u; u += 1 {
		v := st.pair_u[u]
		if v != -1 {
			if v < 0 || v >= g.n_v || st.pair_v[v] != u {
				return VerifyReport{valid = false}
			}
			found := false
			for e := g.offsets[u]; e < g.offsets[u + 1]; e += 1 {
				if g.edges[e] == v {
					found = true
					break
				}
			}
			if !found {
				return VerifyReport{valid = false}
			}
		}
	}

	// 2. Alternating BFS from unmatched U vertices to build Konig certificate
	for u: i32 = 0; u < g.n_u; u += 1 {
		g_vis_u[u] = 0
	}
	for v: i32 = 0; v < g.n_v; v += 1 {
		g_vis_v[v] = 0
	}

	head: i32 = 0
	tail: i32 = 0
	for u: i32 = 0; u < g.n_u; u += 1 {
		if st.pair_u[u] == -1 {
			g_vis_u[u] = 1
			g_vqueue[tail] = u
			tail += 1
		}
	}

	for head < tail {
		u := g_vqueue[head]
		head += 1
		for e := g.offsets[u]; e < g.offsets[u + 1]; e += 1 {
			v := g.edges[e]
			if st.pair_u[u] != v && g_vis_v[v] == 0 {
				g_vis_v[v] = 1
				pu := st.pair_v[v]
				if pu != -1 && g_vis_u[pu] == 0 {
					g_vis_u[pu] = 1
					g_vqueue[tail] = pu
					tail += 1
				}
			}
		}
	}

	cov_size: i32 = 0
	for u: i32 = 0; u < g.n_u; u += 1 {
		in_c := u8(1 - g_vis_u[u])
		g_cov_u[u] = in_c
		cov_size += i32(in_c)
	}
	for v: i32 = 0; v < g.n_v; v += 1 {
		in_c := g_vis_v[v]
		g_cov_v[v] = in_c
		cov_size += i32(in_c)
	}

	// Must equal matching size by Konig's theorem
	if cov_size != matching_size {
		return VerifyReport{valid = false, cover_size = cov_size}
	}

	// Every edge must be covered by C
	for u: i32 = 0; u < g.n_u; u += 1 {
		if g_cov_u[u] != 0 {
			continue
		}
		for e := g.offsets[u]; e < g.offsets[u + 1]; e += 1 {
			v := g.edges[e]
			if g_cov_v[v] == 0 {
				return VerifyReport{valid = false, cover_size = cov_size}
			}
		}
	}

	return VerifyReport{
		valid = true,
		cover_size = cov_size,
		mis_size = (g.n_u + g.n_v) - cov_size,
	}
}
