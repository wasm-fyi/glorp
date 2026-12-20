package main

import "core:simd"

I32x4 :: #simd[4]i32

MAX_DINIC_E :: 16384 // directed half-edges (up to 8192 undirected)

DinicHalfEdge :: struct {
	to:   i32,
	rev:  i32,
	cap:  i32,
	next: i32,
}

DinicSolver :: struct {
	n:        int,
	edge_cnt: i32,
	head:     [MAX_VERTICES]i32,
	cur:      [MAX_VERTICES]i32,
	level:    [MAX_VERTICES]i32,
	queue:    [MAX_VERTICES]i32,
	edges:    [MAX_DINIC_E]DinicHalfEdge,
}

fill_i32_simd :: proc "contextless" (arr: []i32, val: i32) {
	v := I32x4{val, val, val, val}
	n := len(arr)
	i := 0
	for ; i + 4 <= n; i += 4 {
		a := simd.to_array(v)
		arr[i + 0] = a[0]
		arr[i + 1] = a[1]
		arr[i + 2] = a[2]
		arr[i + 3] = a[3]
	}
	for ; i < n; i += 1 {
		arr[i] = val
	}
}

dinic_init :: proc "contextless" (d: ^DinicSolver, n: int) {
	d.n = n
	d.edge_cnt = 0
	fill_i32_simd(d.head[:n], -1)
}

dinic_add_undir :: proc "contextless" (d: ^DinicSolver, u: int, v: int, cap: i32) {
	if u == v || cap <= 0 || int(d.edge_cnt) + 2 > MAX_DINIC_E {
		return
	}
	e0 := d.edge_cnt
	e1 := e0 + 1
	d.edges[e0] = DinicHalfEdge{i32(v), e1, cap, d.head[u]}
	d.head[u] = e0
	d.edges[e1] = DinicHalfEdge{i32(u), e0, cap, d.head[v]}
	d.head[v] = e1
	d.edge_cnt += 2
}

dinic_bfs :: proc "contextless" (d: ^DinicSolver, s: int, t: int) -> bool {
	fill_i32_simd(d.level[:d.n], -1)
	d.level[s] = 0
	q_head := 0
	q_tail := 0
	d.queue[q_tail] = i32(s)
	q_tail += 1

	for q_head < q_tail {
		u := int(d.queue[q_head])
		q_head += 1
		lu := d.level[u] + 1
		e := d.head[u]
		for e != -1 {
			edge := &d.edges[e]
			if edge.cap > 0 {
				v := int(edge.to)
				if d.level[v] < 0 {
					d.level[v] = lu
					d.queue[q_tail] = i32(v)
					q_tail += 1
					if v == t {
						return true
					}
				}
			}
			e = edge.next
		}
	}
	return d.level[t] >= 0
}

dinic_dfs :: proc "contextless" (d: ^DinicSolver, u: int, t: int, pushed: i32) -> i32 {
	if pushed == 0 || u == t {
		return pushed
	}
	target_lvl := d.level[u] + 1
	for d.cur[u] != -1 {
		e := d.cur[u]
		edge := &d.edges[e]
		v := int(edge.to)
		if d.level[v] == target_lvl && edge.cap > 0 {
			tr := pushed
			if edge.cap < tr {
				tr = edge.cap
			}
			flow := dinic_dfs(d, v, t, tr)
			if flow > 0 {
				edge.cap -= flow
				d.edges[edge.rev].cap += flow
				return flow
			}
		}
		d.cur[u] = edge.next
	}
	return 0
}

// Runs Dinic max-flow from s to t. After return, d.level[v] >= 0 marks the S-side of a minimum s-t cut!
dinic_max_flow :: proc "contextless" (d: ^DinicSolver, s: int, t: int) -> i32 {
	INF :: i32(0x3FFFFFFF)
	total_flow: i32 = 0
	for dinic_bfs(d, s, t) {
		for i := 0; i < d.n; i += 1 {
			d.cur[i] = d.head[i]
		}
		for {
			pushed := dinic_dfs(d, s, t, INF)
			if pushed == 0 {
				break
			}
			total_flow += pushed
		}
	}
	// Run final BFS from s to ensure d.level[v] >= 0 exactly marks the S-reachable cut side
	_ = dinic_bfs(d, s, t)
	return total_flow
}

// Direct s-t min-cut on an uncontracted FlowGraph (used to cross-verify the Gomory-Hu tree).
dinic_direct_min_cut :: proc "contextless" (d: ^DinicSolver, g: ^FlowGraph, s: int, t: int) -> i32 {
	dinic_init(d, g.n)
	for i := 0; i < g.m; i += 1 {
		e := g.edges[i]
		dinic_add_undir(d, int(e.u), int(e.v), e.cap)
	}
	return dinic_max_flow(d, s, t)
}
