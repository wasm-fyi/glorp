package main

BoundEdge :: struct {
	u: i32,
	v: i32,
	l: i64,
	u_cap: i64,
}

BoundedGraph :: struct {
	n:     i32,
	m:     i32,
	edges: [MAX_ORIG_EDGES]BoundEdge,
}

FlowResult :: struct {
	feasible:   bool,
	valid:      bool,
	min_flow:   i64,
	max_flow:   i64,
	edge_hash:  u64,
}

BoundedWorkspace :: struct {
	net:         DinicNet,
	saved_flow:  [MAX_HALF_EDGES]i64,
	balance:     [MAX_NODES]i64,
	edge_handle: [MAX_ORIG_EDGES]i32,
	aux_handle:  [MAX_NODES]i32,
	node_net:    [MAX_NODES]i64,
}

fnv1a64_u64 :: proc "contextless" (h_in, v: u64) -> u64 {
	h := h_in
	x := v
	for _ in 0..<8 {
		h ~= (x & 0xFF)
		h *= 0x100000001b3
		x >>= 8
	}
	return h
}

verify_bounds_and_conservation :: proc "contextless" (g: ^BoundedGraph, net: ^DinicNet, ws: ^BoundedWorkspace, has_st: bool, s, t: i32, expected_st_flow: i64) -> (bool, u64) {
	for i in 0..<g.n {
		ws.node_net[i] = 0
	}
	eh := u64(14695981039346656037)
	for i in 0..<g.m {
		be := g.edges[i]
		eid := ws.edge_handle[i]
		f := be.l + net.flow[eid]
		if f < be.l || f > be.u_cap do return false, 0
		ws.node_net[be.u] -= f
		ws.node_net[be.v] += f
		eh = fnv1a64_u64(eh, u64(f))
	}
	for v in 0..<g.n {
		if has_st && v == s {
			if ws.node_net[v] != -expected_st_flow do return false, 0
		} else if has_st && v == t {
			if ws.node_net[v] != expected_st_flow do return false, 0
		} else {
			if ws.node_net[v] != 0 do return false, 0
		}
	}
	return true, eh
}

solve_circulation :: proc "contextless" (g: ^BoundedGraph, ws: ^BoundedWorkspace) -> FlowResult {
	res := FlowResult{feasible = false, valid = true, min_flow = 0, max_flow = 0, edge_hash = 0}
	n := g.n
	super_s := n
	super_t := n + 1
	dinic_reset(&ws.net, n + 2)

	for i in 0..<n {
		ws.balance[i] = 0
	}
	for i in 0..<g.m {
		be := g.edges[i]
		if be.l > be.u_cap || be.l < 0 do return res
		ws.balance[be.u] -= be.l
		ws.balance[be.v] += be.l
		ws.edge_handle[i] = dinic_add_edge(&ws.net, be.u, be.v, be.u_cap - be.l)
	}

	req_flow := i64(0)
	for v in 0..<n {
		if ws.balance[v] > 0 {
			dinic_add_edge(&ws.net, super_s, v, ws.balance[v])
			req_flow += ws.balance[v]
		} else if ws.balance[v] < 0 {
			dinic_add_edge(&ws.net, v, super_t, -ws.balance[v])
		}
	}

	pushed := dinic_max_flow(&ws.net, super_s, super_t)
	if pushed != req_flow do return res

	res.feasible = true
	ok, eh := verify_bounds_and_conservation(g, &ws.net, ws, false, 0, 0, 0)
	res.valid = ok
	res.edge_hash = eh
	return res
}

solve_bounded_st_flow :: proc "contextless" (g: ^BoundedGraph, s, t: i32, ws: ^BoundedWorkspace) -> FlowResult {
	res := FlowResult{feasible = false, valid = true, min_flow = 0, max_flow = 0, edge_hash = 0}
	n := g.n
	super_s := n
	super_t := n + 1
	dinic_reset(&ws.net, n + 2)

	for i in 0..<n {
		ws.balance[i] = 0
	}
	for i in 0..<g.m {
		be := g.edges[i]
		if be.l > be.u_cap || be.l < 0 do return res
		ws.balance[be.u] -= be.l
		ws.balance[be.v] += be.l
		ws.edge_handle[i] = dinic_add_edge(&ws.net, be.u, be.v, be.u_cap - be.l)
	}

	// Add t -> s infinite-capacity feedback edge to turn s-t flow into circulation
	ts_edge := dinic_add_edge(&ws.net, t, s, INF_FLOW)

	req_flow := i64(0)
	aux_cnt := i32(0)
	for v in 0..<n {
		if ws.balance[v] > 0 {
			ws.aux_handle[aux_cnt] = dinic_add_edge(&ws.net, super_s, v, ws.balance[v])
			aux_cnt += 1
			req_flow += ws.balance[v]
		} else if ws.balance[v] < 0 {
			ws.aux_handle[aux_cnt] = dinic_add_edge(&ws.net, v, super_t, -ws.balance[v])
			aux_cnt += 1
		}
	}

	pushed := dinic_max_flow(&ws.net, super_s, super_t)
	if pushed != req_flow do return res

	res.feasible = true
	base_flow := ws.net.flow[ts_edge]

	// Disable super-source/sink auxiliary edges and t->s feedback edge
	ws.net.cap[ts_edge] = 0
	ws.net.flow[ts_edge] = 0
	ws.net.cap[ts_edge ~ 1] = 0
	ws.net.flow[ts_edge ~ 1] = 0
	for i in 0..<aux_cnt {
		ae := ws.aux_handle[i]
		ws.net.cap[ae] = 0
		ws.net.flow[ae] = 0
		ws.net.cap[ae ~ 1] = 0
		ws.net.flow[ae ~ 1] = 0
	}

	// Save feasible base residual flow state for min-flow computation
	for i in 0..<ws.net.ec {
		ws.saved_flow[i] = ws.net.flow[i]
	}

	// 1. Maximum bounded s-t flow
	extra := dinic_max_flow(&ws.net, s, t)
	res.max_flow = base_flow + extra
	ok_max, eh_max := verify_bounds_and_conservation(g, &ws.net, ws, true, s, t, res.max_flow)
	if !ok_max || dinic_bfs(&ws.net, s, t) {
		res.valid = false
		return res
	}

	// 2. Minimum bounded s-t flow: restore feasible base flow and push t -> s
	for i in 0..<ws.net.ec {
		ws.net.flow[i] = ws.saved_flow[i]
	}
	ret := dinic_max_flow(&ws.net, t, s)
	res.min_flow = base_flow - ret
	ok_min, eh_min := verify_bounds_and_conservation(g, &ws.net, ws, true, s, t, res.min_flow)
	if !ok_min || dinic_bfs(&ws.net, t, s) || res.min_flow > res.max_flow {
		res.valid = false
		return res
	}

	res.edge_hash = fnv1a64_u64(eh_max, eh_min)
	return res
}
