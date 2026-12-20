package main

MAX_NODES :: 264
MAX_ORIG_EDGES :: 2048
MAX_HALF_EDGES :: 6144
INF_FLOW :: i64(1_000_000_000_000)

DinicNet :: struct {
	n:       i32,
	ec:      i32,
	head:    [MAX_NODES]i32,
	cur:     [MAX_NODES]i32,
	level:   [MAX_NODES]i32,
	queue:   [MAX_NODES]i32,
	to:      [MAX_HALF_EDGES]i32,
	next:    [MAX_HALF_EDGES]i32,
	cap:     [MAX_HALF_EDGES]i64,
	flow:    [MAX_HALF_EDGES]i64,
}

dinic_reset :: proc "contextless" (net: ^DinicNet, n: i32) {
	net.n = n
	net.ec = 0
	for i in 0..<n {
		net.head[i] = -1
	}
}

dinic_add_edge :: proc "contextless" (net: ^DinicNet, u, v: i32, cap: i64) -> i32 {
	if net.ec + 2 > MAX_HALF_EDGES do return -1
	e_fwd := net.ec
	net.to[e_fwd] = v
	net.cap[e_fwd] = cap
	net.flow[e_fwd] = 0
	net.next[e_fwd] = net.head[u]
	net.head[u] = e_fwd

	e_rev := e_fwd + 1
	net.to[e_rev] = u
	net.cap[e_rev] = 0
	net.flow[e_rev] = 0
	net.next[e_rev] = net.head[v]
	net.head[v] = e_rev

	net.ec += 2
	return e_fwd
}

dinic_bfs :: proc "contextless" (net: ^DinicNet, s, t: i32) -> bool {
	for i in 0..<net.n {
		net.level[i] = -1
	}
	net.level[s] = 0
	qh := i32(0)
	qt := i32(0)
	net.queue[qt] = s
	qt += 1

	for qh < qt {
		u := net.queue[qh]
		qh += 1
		e := net.head[u]
		for e != -1 {
			if net.cap[e] - net.flow[e] > 0 {
				v := net.to[e]
				if net.level[v] == -1 {
					net.level[v] = net.level[u] + 1
					net.queue[qt] = v
					qt += 1
				}
			}
			e = net.next[e]
		}
	}
	return net.level[t] != -1
}

dinic_dfs :: proc "contextless" (net: ^DinicNet, u, t: i32, pushed: i64) -> i64 {
	if pushed == 0 || u == t do return pushed
	e := net.cur[u]
	for e != -1 {
		net.cur[u] = e
		v := net.to[e]
		rem := net.cap[e] - net.flow[e]
		if net.level[v] == net.level[u] + 1 && rem > 0 {
			lim := pushed
			if rem < lim do lim = rem
			tr := dinic_dfs(net, v, t, lim)
			if tr > 0 {
				net.flow[e] += tr
				net.flow[e ~ 1] -= tr
				return tr
			}
		}
		e = net.next[e]
		net.cur[u] = e
	}
	return 0
}

dinic_max_flow :: proc "contextless" (net: ^DinicNet, s, t: i32) -> i64 {
	total := i64(0)
	for dinic_bfs(net, s, t) {
		for i in 0..<net.n {
			net.cur[i] = net.head[i]
		}
		for {
			pushed := dinic_dfs(net, s, t, INF_FLOW)
			if pushed == 0 do break
			total += pushed
		}
	}
	return total
}
