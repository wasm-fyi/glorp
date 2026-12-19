package main

add_edge :: proc "contextless" (inst: ^Matroid_Instance, u, v, color: u32, cost: i32) {
	if inst.num_e >= MAX_E || u == v {
		return
	}
	idx := inst.num_e
	inst.edges[idx] = Edge{
		u     = u16(u),
		v     = u16(v),
		color = u16(color),
		cost  = cost,
	}
	inst.num_e = idx + 1
}

reset_instance :: proc "contextless" (inst: ^Matroid_Instance, n, k: u32, default_cap: u16) {
	inst.num_v = n
	inst.num_e = 0
	inst.num_colors = k
	for c: u32 = 0; c < k; c += 1 {
		inst.color_cap[c] = default_cap
	}
}

// Family 0: Adversarial augmenting-path cascade where greedy gets trapped early.
// A backbone path of n-1 edges shares colors with decoy shortcut chords placed earlier in edge order.
build_adversarial_cascade :: proc "contextless" (inst: ^Matroid_Instance, n: u32, seed: u64) {
	rng := seed
	k := n - 1
	reset_instance(inst, n, k, 1)

	// Decoy edges placed first: form triangles using colors needed by backbone!
	for i: u32 = 0; i + 2 < n; i += 2 {
		add_edge(inst, i, i + 2, i, 17)
		add_edge(inst, i, i + 2, i + 1, 23)
	}
	// Extra cross chords with overlapping colors
	for i: u32 = 0; i + 3 < n; i += 1 {
		c := u32(splitmix64(&rng) % u64(k))
		add_edge(inst, i, i + 3, c, 31 + i32(i & 7))
	}
	// True rainbow spanning path (each edge has distinct color 0..n-2)
	for i: u32 = 0; i + 1 < n; i += 1 {
		add_edge(inst, i, i + 1, i, 10 + i32(i))
	}
	// Additional random multi-edges so exchange graph has rich cycles
	for t: u32 = 0; t < n * 4; t += 1 {
		u := u32(splitmix64(&rng) % u64(n))
		v := u32(splitmix64(&rng) % u64(n))
		if u == v {
			v = (u + 1) % n
		}
		c := u32(splitmix64(&rng) % u64(k))
		w := i32(splitmix64(&rng) % 100) + 1
		add_edge(inst, u, v, c, w)
	}
}

// Family 1: 2D Grid + diagonals with rainbow color classes (exact n-1 rainbow tree embedded + noise)
build_grid_rainbow :: proc "contextless" (inst: ^Matroid_Instance, rows, cols: u32, seed: u64) {
	rng := seed
	n := rows * cols
	k := n - 1
	reset_instance(inst, n, k, 1)

	// Decoy dense chords first
	for r: u32 = 0; r < rows; r += 1 {
		for c: u32 = 0; c < cols; c += 1 {
			u := r * cols + c
			if r + 1 < rows && c + 1 < cols {
				v1 := (r + 1) * cols + (c + 1)
				v2 := (r + 1) * cols + c
				col := u32(splitmix64(&rng) % u64(k))
				add_edge(inst, u, v1, col, 40)
				col2 := u32(splitmix64(&rng) % u64(k))
				add_edge(inst, r * cols + (c + 1), v2, col2, 45)
			}
		}
	}

	// Horizontal and vertical grid edges with planted spanning tree having unique colors
	color_cursor: u32 = 0
	for r: u32 = 0; r < rows; r += 1 {
		for c: u32 = 0; c < cols; c += 1 {
			u := r * cols + c
			if c + 1 < cols {
				v := u + 1
				col := color_cursor
				color_cursor += 1
				add_edge(inst, u, v, col, 10 + i32(col & 15))
			}
			if r + 1 < rows {
				v := u + cols
				col := c == 0 ? color_cursor : u32(splitmix64(&rng) % u64(k))
				if c == 0 {
					color_cursor += 1
				}
				add_edge(inst, u, v, col, 12 + i32(col & 15))
			}
		}
	}
}

// Family 2: Random Erdős-Rényi-like multigraph with general partition matroid capacities (cap 1..3)
build_partition_multigraph :: proc "contextless" (inst: ^Matroid_Instance, n, m, k: u32, seed: u64) {
	rng := seed
	reset_instance(inst, n, k, 1)
	for c: u32 = 0; c < k; c += 1 {
		inst.color_cap[c] = u16(1 + (splitmix64(&rng) % 3))
	}
	for i: u32 = 0; i < m; i += 1 {
		u := u32(splitmix64(&rng) % u64(n))
		v := u32(splitmix64(&rng) % u64(n))
		if u == v {
			v = (u + 1) % n
		}
		c := u32(splitmix64(&rng) % u64(k))
		w := i32(splitmix64(&rng) % 200) + 1
		add_edge(inst, u, v, c, w)
	}
}

// Family 3: Bipartite-like dual-cluster bottleneck graph (forces long alternating paths across clusters)
build_cluster_bottleneck :: proc "contextless" (inst: ^Matroid_Instance, half_n: u32, seed: u64) {
	rng := seed
	n := half_n * 2
	k := n
	reset_instance(inst, n, k, 1)

	// Bridge edges between cluster A and cluster B sharing colors with intra-cluster chords
	for i: u32 = 0; i < half_n; i += 1 {
		u := i
		v := half_n + ((i * 7 + 3) % half_n)
		add_edge(inst, u, v, i, 50)
	}
	// Intra-cluster A edges
	for i: u32 = 0; i + 1 < half_n; i += 1 {
		add_edge(inst, i, i + 1, i, 20)
		add_edge(inst, i, (i + 2) % half_n, (i + 1) % k, 35)
	}
	// Intra-cluster B edges
	for i: u32 = 0; i + 1 < half_n; i += 1 {
		add_edge(inst, half_n + i, half_n + i + 1, half_n + i, 25)
		add_edge(inst, half_n + i, half_n + ((i + 2) % half_n), (half_n + i + 1) % k, 38)
	}
	// Extra random cross-edges
	for t: u32 = 0; t < n * 5; t += 1 {
		u := u32(splitmix64(&rng) % u64(n))
		v := u32(splitmix64(&rng) % u64(n))
		if u == v {
			v = (u + 1) % n
		}
		c := u32(splitmix64(&rng) % u64(k))
		add_edge(inst, u, v, c, i32(splitmix64(&rng) % 120) + 1)
	}
}
