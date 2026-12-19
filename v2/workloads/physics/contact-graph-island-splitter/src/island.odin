package main

import "core:simd"

F32x4 :: simd.f32x4

IslandWorkspace :: struct {
	// Disjoint-set union-find
	uf_parent: [N_BODIES]i32,
	uf_rank: [N_BODIES]i32,

	// DFS state & output island partitions
	visited: [N_BODIES]u8,
	dfs_stack: [N_BODIES]i32,
	body_island: [N_BODIES]i32,
	edge_island: [N_EDGES]i32,

	// Contiguous packed island descriptors
	island_body_order: [N_BODIES]i32,
	island_body_start: [N_BODIES]i32,
	island_body_count: [N_BODIES]i32,
	island_awake: [N_BODIES]u8,
	island_count: i32,
}

// Evaluates per-body kinetic energy in 4-lane SIMD128 and updates sleep timers
update_body_sleep_simd :: proc "contextless" (g: ^ContactGraph) {
	thresh_sq :: 0.008
	for base := 0; base < N_BODIES; base += 4 {
		vx := F32x4{g.vx[base + 0], g.vx[base + 1], g.vx[base + 2], g.vx[base + 3]}
		vy := F32x4{g.vy[base + 0], g.vy[base + 1], g.vy[base + 2], g.vy[base + 3]}
		vz := F32x4{g.vz[base + 0], g.vz[base + 1], g.vz[base + 2], g.vz[base + 3]}
		wx := F32x4{g.wx[base + 0], g.wx[base + 1], g.wx[base + 2], g.wx[base + 3]}
		wy := F32x4{g.wy[base + 0], g.wy[base + 1], g.wy[base + 2], g.wy[base + 3]}
		wz := F32x4{g.wz[base + 0], g.wz[base + 1], g.wz[base + 2], g.wz[base + 3]}

		ke := vx * vx + vy * vy + vz * vz + wx * wx + wy * wy + wz * wz
		ke_arr := simd.to_array(ke)

		for k := 0; k < 4; k += 1 {
			idx := base + k
			if g.is_static[idx] != 0 {
				g.awake[idx] = 0
				continue
			}
			if ke_arr[k] > thresh_sq {
				g.sleep_frames[idx] = 0
				g.awake[idx] = 1
			} else {
				g.sleep_frames[idx] += 1
				if g.sleep_frames[idx] >= 6 {
					g.awake[idx] = 0
				}
			}
		}
	}
}

uf_find :: #force_inline proc "contextless" (ws: ^IslandWorkspace, x_in: i32) -> i32 {
	x := x_in
	for ws.uf_parent[x] != x {
		ws.uf_parent[x] = ws.uf_parent[ws.uf_parent[x]] // path halving
		x = ws.uf_parent[x]
	}
	return x
}

uf_union :: #force_inline proc "contextless" (ws: ^IslandWorkspace, a: i32, b: i32) {
	ra := uf_find(ws, a)
	rb := uf_find(ws, b)
	if ra == rb do return
	if ws.uf_rank[ra] < ws.uf_rank[rb] {
		ws.uf_parent[ra] = rb
	} else if ws.uf_rank[ra] > ws.uf_rank[rb] {
		ws.uf_parent[rb] = ra
	} else {
		ws.uf_parent[rb] = ra
		ws.uf_rank[ra] += 1
	}
}

decompose_islands :: proc "contextless" (g: ^ContactGraph, ws: ^IslandWorkspace) -> bool {
	// 1. Union-Find pass over active dynamic-dynamic edges
	for i := 0; i < N_BODIES; i += 1 {
		ws.uf_parent[i] = i32(i)
		ws.uf_rank[i] = 0
		ws.visited[i] = 0
		ws.body_island[i] = -1
	}
	for e := 0; e < N_EDGES; e += 1 {
		ws.edge_island[e] = -1
		if g.edge_active[e] == 0 do continue
		a := g.edge_a[e]
		b := g.edge_b[e]
		if g.is_static[a] != 0 || g.is_static[b] != 0 do continue
		uf_union(ws, a, b)
	}

	// 2. Iterative DFS to extract contiguous islands & sleep status
	ws.island_count = 0
	packed_cursor: i32 = 0

	for seed := i32(N_STATIC); seed < N_BODIES; seed += 1 {
		if ws.visited[seed] != 0 do continue

		isl_id := ws.island_count
		ws.island_count += 1
		ws.island_body_start[isl_id] = packed_cursor
		any_awake: u8 = 0

		sp: i32 = 0
		ws.visited[seed] = 1
		ws.dfs_stack[sp] = seed
		sp += 1

		for sp > 0 {
			sp -= 1
			u := ws.dfs_stack[sp]
			ws.body_island[u] = isl_id
			ws.island_body_order[packed_cursor] = u
			packed_cursor += 1
			if g.awake[u] != 0 {
				any_awake = 1
			}

			he := g.adj_head[u]
			for he >= 0 {
				v := g.adj_to[he]
				e_id := g.adj_edge_id[he]
				ws.edge_island[e_id] = isl_id
				if ws.visited[v] == 0 {
					ws.visited[v] = 1
					ws.dfs_stack[sp] = v
					sp += 1
				}
				he = g.adj_next[he]
			}
		}

		ws.island_body_count[isl_id] = packed_cursor - ws.island_body_start[isl_id]
		ws.island_awake[isl_id] = any_awake

		// Propagate wakefulness to all bodies in an awake island
		if any_awake != 0 {
			start := ws.island_body_start[isl_id]
			end := start + ws.island_body_count[isl_id]
			for p := start; p < end; p += 1 {
				b_idx := ws.island_body_order[p]
				g.awake[b_idx] = 1
				g.sleep_frames[b_idx] = 0
			}
		}
	}

	// 3. Verify Union-Find root agreement with DFS island decomposition!
	for e := 0; e < N_EDGES; e += 1 {
		if g.edge_active[e] == 0 do continue
		a := g.edge_a[e]
		b := g.edge_b[e]
		if g.is_static[a] != 0 || g.is_static[b] != 0 do continue
		if uf_find(ws, a) != uf_find(ws, b) do return false
		if ws.body_island[a] != ws.body_island[b] do return false
		if ws.edge_island[e] != ws.body_island[a] do return false
	}
	return packed_cursor == (N_BODIES - N_STATIC)
}
