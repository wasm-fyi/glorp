package main

import "core:simd"

INF_DIST :: i32(0x3FFFFFFF)
I32x4 :: #simd[4]i32

HopcroftKarpState :: struct {
	pair_u: [MAX_U]i32,
	pair_v: [MAX_V]i32,
	dist_u: [MAX_U]i32,
	queue:  [MAX_U]i32,
	iter_u: [MAX_U]i32,
}

MatchResult :: struct {
	matching_size: i32,
	phases:        i32,
	total_bfs_vis: i64,
	total_dfs_vis: i64,
}

simd_fill_i32 :: proc "contextless" (dst: []i32, count: i32, val: i32) {
	v := I32x4{val, val, val, val}
	arr := simd.to_array(v)
	i: i32 = 0
	for ; i + 4 <= count; i += 4 {
		dst[i + 0] = arr[0]
		dst[i + 1] = arr[1]
		dst[i + 2] = arr[2]
		dst[i + 3] = arr[3]
	}
	for ; i < count; i += 1 {
		dst[i] = val
	}
}

simd_count_matched :: proc "contextless" (arr: []i32, count: i32) -> i32 {
	neg_one := I32x4{-1, -1, -1, -1}
	ones := I32x4{1, 1, 1, 1}
	zeros := I32x4{0, 0, 0, 0}
	acc := I32x4{0, 0, 0, 0}

	i: i32 = 0
	for ; i + 4 <= count; i += 4 {
		vec := I32x4{arr[i], arr[i + 1], arr[i + 2], arr[i + 3]}
		is_unmatched := simd.lanes_eq(vec, neg_one)
		inc := simd.select(is_unmatched, zeros, ones)
		acc += inc
	}
	total := simd.reduce_add_ordered(acc)
	for ; i < count; i += 1 {
		if arr[i] != -1 {
			total += 1
		}
	}
	return total
}

hk_bfs :: proc "contextless" (g: ^BipartiteGraph, st: ^HopcroftKarpState) -> (found_aug: bool, bfs_vis: i64) {
	head: i32 = 0
	tail: i32 = 0
	min_aug_dist: i32 = INF_DIST

	simd_fill_i32(st.dist_u[:], g.n_u, INF_DIST)

	for u: i32 = 0; u < g.n_u; u += 1 {
		if st.pair_u[u] == -1 {
			st.dist_u[u] = 0
			st.queue[tail] = u
			tail += 1
		}
	}

	vis: i64 = 0
	for head < tail {
		u := st.queue[head]
		head += 1
		du := st.dist_u[u]
		if du >= min_aug_dist {
			continue
		}
		vis += 1

		start := g.offsets[u]
		end := g.offsets[u + 1]
		for e := start; e < end; e += 1 {
			v := g.edges[e]
			pu := st.pair_v[v]
			if pu == -1 {
				if du + 1 < min_aug_dist {
					min_aug_dist = du + 1
				}
				found_aug = true
			} else if st.dist_u[pu] == INF_DIST {
				st.dist_u[pu] = du + 1
				st.queue[tail] = pu
				tail += 1
			}
		}
	}

	return found_aug, vis
}

hk_dfs :: proc "contextless" (g: ^BipartiteGraph, st: ^HopcroftKarpState, u: i32, dfs_vis: ^i64) -> bool {
	dfs_vis^ += 1
	du := st.dist_u[u]
	end := g.offsets[u + 1]

	for st.iter_u[u] < end {
		e := st.iter_u[u]
		st.iter_u[u] = e + 1
		v := g.edges[e]
		pu := st.pair_v[v]
		if pu == -1 {
			st.pair_v[v] = u
			st.pair_u[u] = v
			return true
		}
		if st.dist_u[pu] == du + 1 {
			if hk_dfs(g, st, pu, dfs_vis) {
				st.pair_v[v] = u
				st.pair_u[u] = v
				return true
			}
		}
	}

	st.dist_u[u] = INF_DIST
	return false
}

hopcroft_karp_solve :: proc "contextless" (g: ^BipartiteGraph, st: ^HopcroftKarpState) -> MatchResult {
	simd_fill_i32(st.pair_u[:], g.n_u, -1)
	simd_fill_i32(st.pair_v[:], g.n_v, -1)

	res := MatchResult{}

	for {
		found, bvis := hk_bfs(g, st)
		res.total_bfs_vis += bvis
		if !found {
			break
		}
		res.phases += 1

		for u: i32 = 0; u < g.n_u; u += 1 {
			st.iter_u[u] = g.offsets[u]
		}

		for u: i32 = 0; u < g.n_u; u += 1 {
			if st.pair_u[u] == -1 {
				if hk_dfs(g, st, u, &res.total_dfs_vis) {
					res.matching_size += 1
				}
			}
		}
	}

	// Cross-check matched count with SIMD lane reduction
	cnt_u := simd_count_matched(st.pair_u[:], g.n_u)
	cnt_v := simd_count_matched(st.pair_v[:], g.n_v)
	if cnt_u != res.matching_size || cnt_v != res.matching_size {
		res.matching_size = -1
	}

	return res
}
