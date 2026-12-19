package main

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

graph_reset :: proc "contextless" (g: ^BoundedGraph, n: i32) {
	g.n = n
	g.m = 0
}

graph_add :: proc "contextless" (g: ^BoundedGraph, u, v: i32, l, u_cap: i64) {
	if g.m >= MAX_ORIG_EDGES do return
	g.edges[g.m] = BoundEdge{u = u, v = v, l = l, u_cap = u_cap}
	g.m += 1
}

// Analytical test: 4-node network 0->1 [2,5], 0->2 [1,4], 1->2 [0,2], 1->3 [1,4], 2->3 [2,6].
// Any valid s-t flow satisfies:
// min_flow = 3 (0->1:2, 0->2:1, 1->2:1, 1->3:1, 2->3:2 -> 3 at t!)
// max_flow = 9 (0->1:5, 0->2:4, 1->2:1..2 -> 1->3:4, 2->3:5..6 -> 9 at t!)
build_analytical_st_network :: proc "contextless" (g: ^BoundedGraph) {
	graph_reset(g, 4)
	graph_add(g, 0, 1, 2, 5)
	graph_add(g, 0, 2, 1, 4)
	graph_add(g, 1, 2, 0, 2)
	graph_add(g, 1, 3, 1, 4)
	graph_add(g, 2, 3, 2, 6)
}

// Feasible circulation built from an exact planted positive cycle sum
build_feasible_circulation_network :: proc "contextless" (g: ^BoundedGraph, n: i32, seed: u64) {
	graph_reset(g, n)
	rng := seed
	// Add several overlapping directed cycles with guaranteed feasible flow inside [l, u]
	for c in 0..<48 {
		len_c := i32(4 + (splitmix64(&rng) % 7))
		start := i32(splitmix64(&rng) % u64(n))
		flow_amt := i64(2 + (splitmix64(&rng) % 8))
		prev := start
		for step in 1..=len_c {
			nxt := start
			if step < len_c {
				nxt = (start + step * 5 + i32(c * 3)) % n
				if nxt == prev do nxt = (nxt + 1) % n
			}
			slack_lo := i64(splitmix64(&rng) % 3)
			slack_hi := i64(2 + (splitmix64(&rng) % 10))
			l := flow_amt - slack_lo
			if l < 0 do l = 0
			u_cap := flow_amt + slack_hi
			graph_add(g, prev, nxt, l, u_cap)
			prev = nxt
		}
	}
}

// Layered supply-demand transit DAG where every edge has nonzero lower bound
// constructed from valid s-t paths so feasibility is guaranteed.
build_layered_bounded_network :: proc "contextless" (g: ^BoundedGraph, layers, width: i32, seed: u64) {
	n := 2 + layers * width
	if n > MAX_NODES - 4 do return
	graph_reset(g, n)
	rng := seed
	s := i32(0)
	t := n - 1

	// Maintain exact edge flows on layered DAG edges first, then derive [l, u] around them
	edge_flow: [MAX_ORIG_EDGES]i64
	ec := i32(0)

	// Build base DAG topology: s -> layer 0 -> ... -> layer L-1 -> t
	for w in 0..<width {
		graph_add(g, s, 1 + w, 0, 0)
		edge_flow[ec] = 0
		ec += 1
	}
	for l in 0..<layers-1 {
		base_u := 1 + l * width
		base_v := 1 + (l + 1) * width
		for u_off in 0..<width {
			u := base_u + u_off
			for d in 0..<3 {
				v_off := (u_off + i32(d) + i32(splitmix64(&rng) % 2)) % width
				graph_add(g, u, base_v + v_off, 0, 0)
				edge_flow[ec] = 0
				ec += 1
			}
		}
	}
	last_base := 1 + (layers - 1) * width
	for w in 0..<width {
		graph_add(g, last_base + w, t, 0, 0)
		edge_flow[ec] = 0
		ec += 1
	}

	// Route deterministic s-t witness paths to assign feasible positive flows
	for p in 0..<96 {
		amt := i64(1 + (splitmix64(&rng) % 5))
		// Pick s -> layer0 edge
		e_s := i32(p) % width
		edge_flow[e_s] += amt
		cur_w := e_s
		for l in 0..<layers-1 {
			base_idx := width + l * width * 3 + cur_w * 3
			pick := i32(splitmix64(&rng) % 3)
			ei := base_idx + pick
			edge_flow[ei] += amt
			cur_w = g.edges[ei].v - (1 + (l + 1) * width)
		}
		e_t := width + (layers - 1) * width * 3 + cur_w
		edge_flow[e_t] += amt
	}

	// Convert witness flows into tight nonzero [l, u] bounds
	for i in 0..<g.m {
		f := edge_flow[i]
		lo := f - i64(splitmix64(&rng) % 4)
		if lo < 1 && f >= 1 do lo = 1
		if lo < 0 do lo = 0
		hi := f + i64(2 + (splitmix64(&rng) % 12))
		g.edges[i].l = lo
		g.edges[i].u_cap = hi
	}

	// Add optional 0-lower-bound cross shortcuts in later layers
	for l in 1..<layers-1 {
		base_u := 1 + l * width
		u := base_u + i32(splitmix64(&rng) % u64(width))
		v := base_u + width + i32(splitmix64(&rng) % u64(width))
		graph_add(g, u, v, 0, i64(4 + (splitmix64(&rng) % 10)))
	}
}

build_infeasible_network :: proc "contextless" (g: ^BoundedGraph) {
	graph_reset(g, 6)
	// Node 1 has incoming lower bound 10+8=18, but outgoing upper bound 6+7=13 -> infeasible!
	graph_add(g, 0, 1, 10, 15)
	graph_add(g, 0, 2, 8, 12)
	graph_add(g, 2, 1, 8, 10)
	graph_add(g, 1, 3, 2, 6)
	graph_add(g, 1, 4, 3, 7)
	graph_add(g, 3, 5, 2, 10)
	graph_add(g, 4, 5, 3, 10)
}
