package main

import "core:simd"

MAX_VERTS :: 512
MAX_EDGES :: 8192

U64x2 :: #simd[2]u64
F32x4 :: #simd[4]f32

GraphCSR :: struct {
	n:        int,
	m:        int,
	row_ptr:  [MAX_VERTS + 1]i32,
	col_idx:  [MAX_EDGES]i32,
	deg:      [MAX_VERTS]i32,
}

BitBfsWorkspace :: struct {
	visited:     [MAX_VERTS]U64x2,
	frontier:    [MAX_VERTS]U64x2,
	next_front:  [MAX_VERTS]U64x2,
	centrality:  [MAX_VERTS]f32,
	active_list: [MAX_VERTS]i32,
	next_list:   [MAX_VERTS]i32,
}

popcount_u64 :: proc "contextless" (x_in: u64) -> u32 {
	x := x_in
	x = x - ((x >> 1) & 0x5555555555555555)
	x = (x & 0x3333333333333333) + ((x >> 2) & 0x3333333333333333)
	x = (x + (x >> 4)) & 0x0F0F0F0F0F0F0F0F
	return u32((x * 0x0101010101010101) >> 56)
}

popcount_u64x2 :: proc "contextless" (v: U64x2) -> u32 {
	arr := simd.to_array(v)
	return popcount_u64(arr[0]) + popcount_u64(arr[1])
}

// Performs a 128-source bit-parallel BFS sweep over a CSR graph and accumulates
// harmonic centrality 1/d(s, v) into ws.centrality[v] for all reached vertices.
// Note: for an undirected graph (symmetric CSR), reachability from s to v at distance d
// equals reachability from v to s, so accumulating into v computes exact harmonic
// centrality of v with respect to the source batch.
bit_bfs_batch_128 :: proc "contextless" (
	g: ^GraphCSR,
	ws: ^BitBfsWorkspace,
	sources: []i32,
	weight_scale: f32,
) {
	n := g.n
	num_src := len(sources)
	if num_src == 0 || num_src > 128 {
		return
	}

	zero_v := U64x2{0, 0}
	for i := 0; i < n; i += 1 {
		ws.visited[i] = zero_v
		ws.frontier[i] = zero_v
		ws.next_front[i] = zero_v
	}

	active_cnt := 0
	for b := 0; b < num_src; b += 1 {
		s := sources[b]
		if s < 0 || int(s) >= n {
			continue
		}
		lane := b >> 6
		bit := u64(1) << u32(b & 63)
		mask := U64x2{bit, 0} if lane == 0 else U64x2{0, bit}

		prev := ws.visited[s]
		if simd.to_array(prev)[lane] == 0 && simd.to_array(prev)[1 - lane] == 0 {
			ws.active_list[active_cnt] = s
			active_cnt += 1
		}
		ws.visited[s] = prev | mask
		ws.frontier[s] = ws.frontier[s] | mask
	}

	dist: i32 = 1
	for active_cnt > 0 {
		inv_d := weight_scale / f32(dist)
		next_cnt := 0

		for idx := 0; idx < active_cnt; idx += 1 {
			u := ws.active_list[idx]
			f_u := ws.frontier[u]
			ws.frontier[u] = zero_v

			start := g.row_ptr[u]
			end := g.row_ptr[u + 1]
			for e := start; e < end; e += 1 {
				v := g.col_idx[e]
				vis_v := ws.visited[v]
				unseen := f_u & (~vis_v)
				arr := simd.to_array(unseen)
				if (arr[0] | arr[1]) != 0 {
					nf_v := ws.next_front[v]
					nf_arr := simd.to_array(nf_v)
					if (nf_arr[0] | nf_arr[1]) == 0 {
						ws.next_list[next_cnt] = v
						next_cnt += 1
					}
					ws.next_front[v] = nf_v | unseen
					ws.visited[v] = vis_v | unseen
				}
			}
		}

		if next_cnt == 0 {
			break
		}

		// Accumulate harmonic contributions 1/dist for newly discovered vertices in batches of 4
		j := 0
		inv_vec := F32x4{inv_d, inv_d, inv_d, inv_d}
		for ; j + 4 <= next_cnt; j += 4 {
			v0 := ws.next_list[j + 0]
			v1 := ws.next_list[j + 1]
			v2 := ws.next_list[j + 2]
			v3 := ws.next_list[j + 3]

			c0 := popcount_u64x2(ws.next_front[v0])
			c1 := popcount_u64x2(ws.next_front[v1])
			c2 := popcount_u64x2(ws.next_front[v2])
			c3 := popcount_u64x2(ws.next_front[v3])

			ws.frontier[v0] = ws.next_front[v0]
			ws.frontier[v1] = ws.next_front[v1]
			ws.frontier[v2] = ws.next_front[v2]
			ws.frontier[v3] = ws.next_front[v3]
			ws.next_front[v0] = zero_v
			ws.next_front[v1] = zero_v
			ws.next_front[v2] = zero_v
			ws.next_front[v3] = zero_v

			cnt_f := F32x4{f32(c0), f32(c1), f32(c2), f32(c3)}
			cur_c := F32x4{ws.centrality[v0], ws.centrality[v1], ws.centrality[v2], ws.centrality[v3]}
			upd := cur_c + cnt_f * inv_vec
			uarr := simd.to_array(upd)
			ws.centrality[v0] = uarr[0]
			ws.centrality[v1] = uarr[1]
			ws.centrality[v2] = uarr[2]
			ws.centrality[v3] = uarr[3]

			ws.active_list[j + 0] = v0
			ws.active_list[j + 1] = v1
			ws.active_list[j + 2] = v2
			ws.active_list[j + 3] = v3
		}
		for ; j < next_cnt; j += 1 {
			v := ws.next_list[j]
			nf := ws.next_front[v]
			ws.frontier[v] = nf
			ws.next_front[v] = zero_v
			cnt := popcount_u64x2(nf)
			ws.centrality[v] += f32(cnt) * inv_d
			ws.active_list[j] = v
		}

		active_cnt = next_cnt
		dist += 1
	}
}

// Exact harmonic centrality across all N vertices via 128-source bit-parallel sweeps.
compute_exact_harmonic :: proc "contextless" (g: ^GraphCSR, ws: ^BitBfsWorkspace) {
	n := g.n
	for i := 0; i < n; i += 1 {
		ws.centrality[i] = 0.0
	}
	batch: [128]i32
	for base := 0; base < n; base += 128 {
		cnt := n - base
		if cnt > 128 {
			cnt = 128
		}
		for k := 0; k < cnt; k += 1 {
			batch[k] = i32(base + k)
		}
		bit_bfs_batch_128(g, ws, batch[:cnt], 1.0)
	}
}

// Pivot-sampled harmonic centrality: selects K=128 stratified + high-degree pivots
// and runs a single 128-source SIMD bit-parallel BFS sweep, scaling by (n-1)/K.
compute_pivot_harmonic :: proc "contextless" (
	g: ^GraphCSR,
	ws: ^BitBfsWorkspace,
	seed: u64,
	k_pivots: int,
) {
	n := g.n
	for i := 0; i < n; i += 1 {
		ws.centrality[i] = 0.0
	}
	if k_pivots <= 0 || n <= 1 {
		return
	}

	// Deterministic permutation via LCG/SplitMix to pick diverse pivots
	used: [MAX_VERTS]bool
	pivots: [128]i32
	k := k_pivots
	if k > 128 {
		k = 128
	}
	if k > n {
		k = n
	}

	// First pick top-16 highest degree vertices so hub distances are exact
	picked := 0
	top_hubs := 16
	if top_hubs > k {
		top_hubs = k
	}
	for h := 0; h < top_hubs; h += 1 {
		best_v := -1
		best_d: i32 = -1
		for v := 0; v < n; v += 1 {
			if !used[v] && g.deg[v] > best_d {
				best_d = g.deg[v]
				best_v = v
			}
		}
		if best_v >= 0 {
			used[best_v] = true
			pivots[picked] = i32(best_v)
			picked += 1
		}
	}

	s := seed
	for picked < k {
		s += 0x9E3779B97F4A7C15
		z := (s ~ (s >> 30)) * 0xBF58476D1CE4E5B9
		z = (z ~ (z >> 27)) * 0x94D049BB133111EB
		z = z ~ (z >> 31)
		cand := int(z % u64(n))
		for used[cand] {
			cand += 1
			if cand >= n {
				cand = 0
			}
		}
		used[cand] = true
		pivots[picked] = i32(cand)
		picked += 1
	}

	scale := f32(n - 1) / f32(picked)
	bit_bfs_batch_128(g, ws, pivots[:picked], scale)
}

// Scalar single-source BFS reference check on small graphs to assert bit-parallel exactness.
scalar_harmonic_single :: proc "contextless" (g: ^GraphCSR, target: i32) -> f32 {
	dist: [MAX_VERTS]i32
	queue: [MAX_VERTS]i32
	for i := 0; i < g.n; i += 1 {
		dist[i] = -1
	}
	dist[target] = 0
	head := 0
	tail := 0
	queue[tail] = target
	tail += 1

	sum: f32 = 0.0
	for head < tail {
		u := queue[head]
		head += 1
		du := dist[u]
		if du > 0 {
			sum += 1.0 / f32(du)
		}
		for e := g.row_ptr[u]; e < g.row_ptr[u + 1]; e += 1 {
			v := g.col_idx[e]
			if dist[v] < 0 {
				dist[v] = du + 1
				queue[tail] = v
				tail += 1
			}
		}
	}
	return sum
}
