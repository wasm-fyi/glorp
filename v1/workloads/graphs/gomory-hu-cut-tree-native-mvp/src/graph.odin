package main

MAX_VERTICES :: 128
MAX_UNDIR_EDGES :: 2048

UndirEdge :: struct {
	u:   i32,
	v:   i32,
	cap: i32,
}

FlowGraph :: struct {
	n:     int,
	m:     int,
	edges: [MAX_UNDIR_EDGES]UndirEdge,
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9E3779B97F4A7C15
	z := state^
	z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ~ (z >> 27)) * 0x94D049BB133111EB
	return z ~ (z >> 31)
}

add_undir_edge :: proc "contextless" (g: ^FlowGraph, u: int, v: int, cap: i32) {
	if u == v || cap <= 0 || g.m >= MAX_UNDIR_EDGES {
		return
	}
	g.edges[g.m] = UndirEdge{i32(u), i32(v), cap}
	g.m += 1
}

// 1. Known-answer 10-vertex graph with asymmetric capacities and clear bottleneck cuts.
gen_known_10_graph :: proc "contextless" (g: ^FlowGraph) {
	g.n = 10
	g.m = 0
	edges := [18][3]i32{
		{0, 1, 14}, {0, 2, 11}, {1, 2, 8}, {1, 3, 9}, {2, 3, 7},
		{2, 4, 4},  {3, 4, 3},  // bottleneck bridge between {0,1,2,3} and {4,5,6,7}
		{4, 5, 16}, {4, 6, 12}, {5, 6, 10}, {5, 7, 15}, {6, 7, 11},
		{7, 8, 5},  {6, 8, 2},  // bottleneck to {8, 9}
		{8, 9, 20}, {0, 5, 2}, {3, 7, 3}, {1, 9, 1},
	}
	for i := 0; i < 18; i += 1 {
		add_undir_edge(g, int(edges[i][0]), int(edges[i][1]), edges[i][2])
	}
}

// 2. Clustered community network (N=64, 4 dense clusters bridged by sparse cuts).
gen_clustered_network :: proc "contextless" (g: ^FlowGraph, seed: u64) {
	g.n = 64
	g.m = 0
	rng := seed
	cluster_size := 16
	for c := 0; c < 4; c += 1 {
		base := c * cluster_size
		for i := 0; i < cluster_size; i += 1 {
			// Ring + chord inside cluster
			u := base + i
			v1 := base + ((i + 1) % cluster_size)
			v2 := base + ((i + 3) % cluster_size)
			add_undir_edge(g, u, v1, i32(25 + (splitmix64(&rng) % 40)))
			add_undir_edge(g, u, v2, i32(18 + (splitmix64(&rng) % 30)))
			for k := 0; k < 2; k += 1 {
				v3 := base + int(splitmix64(&rng) % u64(cluster_size))
				add_undir_edge(g, u, v3, i32(12 + (splitmix64(&rng) % 25)))
			}
		}
	}
	// Sparse inter-cluster bottlenecks
	for c := 0; c < 4; c += 1 {
		next_c := (c + 1) % 4
		for b := 0; b < 3; b += 1 {
			u := c * cluster_size + int(splitmix64(&rng) % u64(cluster_size))
			v := next_c * cluster_size + int(splitmix64(&rng) % u64(cluster_size))
			add_undir_edge(g, u, v, i32(3 + (splitmix64(&rng) % 9)))
		}
	}
}

// 3. Weighted 8x10 grid with diagonals and long-range chords (N=80).
gen_grid_with_chords :: proc "contextless" (g: ^FlowGraph, seed: u64) {
	rows :: 8
	cols :: 10
	g.n = rows * cols
	g.m = 0
	rng := seed
	for r := 0; r < rows; r += 1 {
		for c := 0; c < cols; c += 1 {
			u := r * cols + c
			if c + 1 < cols {
				add_undir_edge(g, u, u + 1, i32(10 + (splitmix64(&rng) % 30)))
			}
			if r + 1 < rows {
				add_undir_edge(g, u, u + cols, i32(10 + (splitmix64(&rng) % 30)))
			}
			if r + 1 < rows && c + 1 < cols && ((r + c) & 1) == 0 {
				add_undir_edge(g, u, u + cols + 1, i32(5 + (splitmix64(&rng) % 15)))
			}
		}
	}
	// Add 24 random chords
	for i := 0; i < 24; i += 1 {
		u := int(splitmix64(&rng) % u64(g.n))
		v := int(splitmix64(&rng) % u64(g.n))
		add_undir_edge(g, u, v, i32(4 + (splitmix64(&rng) % 18)))
	}
}

// 4. Multi-ring hierarchical transport backbone (N=96).
gen_hierarchical_ring :: proc "contextless" (g: ^FlowGraph, seed: u64) {
	g.n = 96
	g.m = 0
	rng := seed
	// 6 local rings of 16 nodes each, with cross-ring backbone links
	for r := 0; r < 6; r += 1 {
		base := r * 16
		for i := 0; i < 16; i += 1 {
			add_undir_edge(g, base + i, base + ((i + 1) % 16), i32(20 + (splitmix64(&rng) % 25)))
			if i % 4 == 0 {
				add_undir_edge(g, base + i, base + ((i + 8) % 16), i32(15 + (splitmix64(&rng) % 20)))
			}
		}
		// Backbone connections to ring (r+1)%6 and (r+2)%6
		nr1 := ((r + 1) % 6) * 16
		nr2 := ((r + 2) % 6) * 16
		add_undir_edge(g, base + 0, nr1 + 0, i32(8 + (splitmix64(&rng) % 14)))
		add_undir_edge(g, base + 4, nr1 + 4, i32(6 + (splitmix64(&rng) % 12)))
		add_undir_edge(g, base + 8, nr2 + 8, i32(5 + (splitmix64(&rng) % 10)))
	}
}
