package main

MAX_V :: 1024
MAX_E :: 8192
MAX_DELTA :: 512
NUM_BUCKETS :: MAX_DELTA * 2 + 1

DirGraph :: struct {
	n:        i32,
	m:        i32,
	out_head: [MAX_V]i32,
	in_head:  [MAX_V]i32,
	edge_u:   [MAX_E]i32,
	edge_v:   [MAX_E]i32,
	edge_w:   [MAX_E]i32,
	out_next: [MAX_E]i32,
	in_next:  [MAX_E]i32,
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

fnv_mix_u64 :: proc "contextless" (h_in, v: u64) -> u64 {
	h := h_in ~ v
	h *= 1099511628211
	return h
}

graph_init :: proc "contextless" (g: ^DirGraph, n: i32) {
	g.n = n
	g.m = 0
	for i in 0 ..< n {
		g.out_head[i] = -1
		g.in_head[i] = -1
	}
}

graph_add_edge :: proc "contextless" (g: ^DirGraph, u, v, w: i32) {
	if u == v || g.m >= MAX_E {
		return
	}
	e := g.m
	g.m += 1
	g.edge_u[e] = u
	g.edge_v[e] = v
	g.edge_w[e] = w
	g.out_next[e] = g.out_head[u]
	g.out_head[u] = e
	g.in_next[e] = g.in_head[v]
	g.in_head[v] = e
}

build_dependency_digraph :: proc "contextless" (g: ^DirGraph, n, avg_deg: i32, back_pct: i32, seed: u64) {
	graph_init(g, n)
	rng := seed

	// Forward layered DAG spine plus controlled cycle-inducing back-edges
	for u in 0 ..< n {
		deg := 1 + i32(splitmix64(&rng) % u64(avg_deg))
		for _ in 0 ..< deg {
			r := splitmix64(&rng)
			is_back := i32(r % 100) < back_pct
			v: i32
			if is_back {
				span := 1 + i32((r >> 8) % u64(n / 4 + 2))
				v = u - span
				if v < 0 {
					v = (u + n - 1) % n
				}
			} else {
				span := 1 + i32((r >> 8) % u64(n / 3 + 2))
				v = u + span
				if v >= n {
					v = (u + 1) % n
				}
			}
			if v != u {
				w := 1 + i32((r >> 20) % 16)
				graph_add_edge(g, u, v, w)
			}
		}
	}
}
