package main

N_STATIC :: 32
N_BODIES :: 512
N_EDGES :: 960

ContactGraph :: struct {
	// SoA velocities for 4-lane SIMD kinetic energy check
	vx: [N_BODIES]f32,
	vy: [N_BODIES]f32,
	vz: [N_BODIES]f32,
	wx: [N_BODIES]f32,
	wy: [N_BODIES]f32,
	wz: [N_BODIES]f32,
	is_static: [N_BODIES]u8,
	awake: [N_BODIES]u8,
	sleep_frames: [N_BODIES]i32,

	// Contact / joint edges
	edge_a: [N_EDGES]i32,
	edge_b: [N_EDGES]i32,
	edge_active: [N_EDGES]u8,

	// Adjacency list for DFS traversal (2 directed half-edges per contact)
	adj_head: [N_BODIES]i32,
	adj_to: [N_EDGES * 2]i32,
	adj_next: [N_EDGES * 2]i32,
	adj_edge_id: [N_EDGES * 2]i32,
	adj_count: i32,
}

lcg_next :: #force_inline proc "contextless" (s: ^u32) -> u32 {
	s^ = s^ * 1664525 + 1013904223
	return s^
}

lcg_float :: #force_inline proc "contextless" (s: ^u32, lo, hi: f32) -> f32 {
	r := lcg_next(s) >> 8
	t := f32(r) * (1.0 / 16777216.0)
	return lo + (hi - lo) * t
}

init_contact_graph :: proc "contextless" (g: ^ContactGraph) {
	rng: u32 = 0x151A4D52

	for i := 0; i < N_BODIES; i += 1 {
		if i < N_STATIC {
			g.is_static[i] = 1
			g.vx[i] = 0; g.vy[i] = 0; g.vz[i] = 0
			g.wx[i] = 0; g.wy[i] = 0; g.wz[i] = 0
			g.awake[i] = 0
			g.sleep_frames[i] = 100
		} else {
			g.is_static[i] = 0
			// Create clusters: some nearly at rest (sleep-eligible), some active
			cluster := (i - N_STATIC) / 24
			if (cluster & 3) == 0 {
				g.vx[i] = lcg_float(&rng, -0.015, 0.015)
				g.vy[i] = lcg_float(&rng, -0.015, 0.015)
				g.vz[i] = lcg_float(&rng, -0.015, 0.015)
				g.wx[i] = lcg_float(&rng, -0.02, 0.02)
				g.wy[i] = 0
				g.wz[i] = 0
				g.sleep_frames[i] = 5
			} else {
				g.vx[i] = lcg_float(&rng, -1.8, 1.8)
				g.vy[i] = lcg_float(&rng, -2.5, 1.5)
				g.vz[i] = lcg_float(&rng, -1.8, 1.8)
				g.wx[i] = lcg_float(&rng, -1.2, 1.2)
				g.wy[i] = lcg_float(&rng, -1.2, 1.2)
				g.wz[i] = lcg_float(&rng, -1.2, 1.2)
				g.sleep_frames[i] = 0
			}
			g.awake[i] = 1
		}
	}

	// Build 20 loosely separated physical piles (24 dynamic bodies per pile) + occasional bridges
	for e := 0; e < N_EDGES; e += 1 {
		if e < 720 {
			pile := (e / 36) % 20
			base := N_STATIC + pile * 24
			local_a := (e * 5) % 24
			local_b := (local_a + 1 + (e % 5)) % 24
			if local_a == 0 && (e % 7) == 0 {
				// Ground contact with static body (must NOT merge two piles!)
				g.edge_a[e] = i32(pile % N_STATIC)
				g.edge_b[e] = i32(base + local_b)
			} else {
				g.edge_a[e] = i32(base + local_a)
				g.edge_b[e] = i32(base + local_b)
			}
		} else {
			// Dynamic cross-cluster or intra-cluster contacts toggled across frames
			a := N_STATIC + ((e * 13) % (N_BODIES - N_STATIC))
			b := N_STATIC + ((a - N_STATIC + 1 + (e % 7)) % (N_BODIES - N_STATIC))
			g.edge_a[e] = i32(a)
			g.edge_b[e] = i32(b)
		}
		g.edge_active[e] = 1
	}
}

rebuild_adjacency :: proc "contextless" (g: ^ContactGraph) {
	for i := 0; i < N_BODIES; i += 1 {
		g.adj_head[i] = -1
	}
	g.adj_count = 0

	for e := 0; e < N_EDGES; e += 1 {
		if g.edge_active[e] == 0 do continue
		a := g.edge_a[e]
		b := g.edge_b[e]
		// Static bodies do not bridge separate islands!
		if g.is_static[a] != 0 || g.is_static[b] != 0 do continue

		h1 := g.adj_count
		g.adj_count += 1
		g.adj_to[h1] = b
		g.adj_edge_id[h1] = i32(e)
		g.adj_next[h1] = g.adj_head[a]
		g.adj_head[a] = h1

		h2 := g.adj_count
		g.adj_count += 1
		g.adj_to[h2] = a
		g.adj_edge_id[h2] = i32(e)
		g.adj_next[h2] = g.adj_head[b]
		g.adj_head[b] = h2
	}
}
