package main

EadesWorkspace :: struct {
	active:      [MAX_V]u8,
	in_deg:      [MAX_V]i32,
	out_deg:     [MAX_V]i32,
	bucket_kind: [MAX_V]i32, // 0=none, 1=source, 2=sink, 3=delta
	bucket_idx:  [MAX_V]i32,
	prev_v:      [MAX_V]i32,
	next_v:      [MAX_V]i32,

	source_head: i32,
	sink_head:   i32,
	delta_heads: [NUM_BUCKETS]i32,
	max_bucket:  i32,

	s1:          [MAX_V]i32,
	s2:          [MAX_V]i32,
	order:       [MAX_V]i32,
	pos:         [MAX_V]i32,
	kahn_in:     [MAX_V]i32,
	kahn_q:      [MAX_V]i32,
}

EadesResult :: struct {
	fas_edges:   i32,
	fas_weight:  i64,
	total_edges: i32,
	dag_valid:   bool,
	digest:      u64,
}

clamp_delta_idx :: proc "contextless" (d: i32) -> i32 {
	clamped := d
	if clamped < -MAX_DELTA do clamped = -MAX_DELTA
	if clamped > MAX_DELTA do clamped = MAX_DELTA
	return clamped + MAX_DELTA
}

bucket_remove :: proc "contextless" (ws: ^EadesWorkspace, v: i32) {
	kind := ws.bucket_kind[v]
	if kind == 0 do return
	p := ws.prev_v[v]
	nx := ws.next_v[v]

	if kind == 1 {
		if p != -1 do ws.next_v[p] = nx
		else do ws.source_head = nx
	} else if kind == 2 {
		if p != -1 do ws.next_v[p] = nx
		else do ws.sink_head = nx
	} else {
		b := ws.bucket_idx[v]
		if p != -1 do ws.next_v[p] = nx
		else do ws.delta_heads[b] = nx
	}
	if nx != -1 do ws.prev_v[nx] = p
	ws.bucket_kind[v] = 0
	ws.bucket_idx[v] = -1
	ws.prev_v[v] = -1
	ws.next_v[v] = -1
}

bucket_insert :: proc "contextless" (ws: ^EadesWorkspace, v: i32) {
	if ws.active[v] == 0 do return
	if ws.in_deg[v] == 0 {
		// Source bucket
		old := ws.source_head
		ws.prev_v[v] = -1
		ws.next_v[v] = old
		if old != -1 do ws.prev_v[old] = v
		ws.source_head = v
		ws.bucket_kind[v] = 1
		ws.bucket_idx[v] = 0
	} else if ws.out_deg[v] == 0 {
		// Sink bucket
		old := ws.sink_head
		ws.prev_v[v] = -1
		ws.next_v[v] = old
		if old != -1 do ws.prev_v[old] = v
		ws.sink_head = v
		ws.bucket_kind[v] = 2
		ws.bucket_idx[v] = 0
	} else {
		b := clamp_delta_idx(ws.out_deg[v] - ws.in_deg[v])
		old := ws.delta_heads[b]
		ws.prev_v[v] = -1
		ws.next_v[v] = old
		if old != -1 do ws.prev_v[old] = v
		ws.delta_heads[b] = v
		ws.bucket_kind[v] = 3
		ws.bucket_idx[v] = b
		if b > ws.max_bucket {
			ws.max_bucket = b
		}
	}
}

peel_vertex :: proc "contextless" (g: ^DirGraph, ws: ^EadesWorkspace, u: i32) {
	bucket_remove(ws, u)
	ws.active[u] = 0

	// Decrement in_deg of active out-neighbors
	e := g.out_head[u]
	for e != -1 {
		v := g.edge_v[e]
		if ws.active[v] != 0 {
			bucket_remove(ws, v)
			ws.in_deg[v] -= 1
			bucket_insert(ws, v)
		}
		e = g.out_next[e]
	}

	// Decrement out_deg of active in-neighbors
	e = g.in_head[u]
	for e != -1 {
		p := g.edge_u[e]
		if ws.active[p] != 0 {
			bucket_remove(ws, p)
			ws.out_deg[p] -= 1
			bucket_insert(ws, p)
		}
		e = g.in_next[e]
	}
}

solve_eades_fas :: proc "contextless" (g: ^DirGraph, ws: ^EadesWorkspace) -> EadesResult {
	n := g.n
	ws.source_head = -1
	ws.sink_head = -1
	ws.max_bucket = -1
	for b in 0 ..< NUM_BUCKETS {
		ws.delta_heads[b] = -1
	}

	for i in 0 ..< n {
		ws.active[i] = 1
		ws.in_deg[i] = 0
		ws.out_deg[i] = 0
		ws.bucket_kind[i] = 0
		ws.bucket_idx[i] = -1
		ws.prev_v[i] = -1
		ws.next_v[i] = -1
	}

	for e in 0 ..< g.m {
		ws.out_deg[g.edge_u[e]] += 1
		ws.in_deg[g.edge_v[e]] += 1
	}

	for i in 0 ..< n {
		bucket_insert(ws, i)
	}

	s1_len: i32 = 0
	s2_len: i32 = 0
	rem := n

	for rem > 0 {
		// 1. Peel all sinks into s2
		for ws.sink_head != -1 {
			v := ws.sink_head
			peel_vertex(g, ws, v)
			ws.s2[s2_len] = v
			s2_len += 1
			rem -= 1
		}

		// 2. Peel all sources into s1
		for ws.source_head != -1 {
			u := ws.source_head
			peel_vertex(g, ws, u)
			ws.s1[s1_len] = u
			s1_len += 1
			rem -= 1
		}

		if rem == 0 do break

		// If peeling sources exposed sinks, loop back before choosing delta vertex
		if ws.sink_head != -1 do continue

		// 3. Pick vertex with maximum (out_deg - in_deg)
		for ws.max_bucket >= 0 && ws.delta_heads[ws.max_bucket] == -1 {
			ws.max_bucket -= 1
		}
		if ws.max_bucket < 0 do break

		best := ws.delta_heads[ws.max_bucket]
		peel_vertex(g, ws, best)
		ws.s1[s1_len] = best
		s1_len += 1
		rem -= 1
	}

	// Concatenate s1 followed by reversed s2
	ord_idx: i32 = 0
	for i in 0 ..< s1_len {
		v := ws.s1[i]
		ws.order[ord_idx] = v
		ws.pos[v] = ord_idx
		ord_idx += 1
	}
	for i := s2_len - 1; i >= 0; i -= 1 {
		v := ws.s2[i]
		ws.order[ord_idx] = v
		ws.pos[v] = ord_idx
		ord_idx += 1
	}

	// Collect feedback arcs (edges pointing backward in order) and verify remaining graph is a DAG
	for i in 0 ..< n {
		ws.kahn_in[i] = 0
	}
	fas_count: i32 = 0
	fas_weight: i64 = 0
	h: u64 = 14695981039346656037

	for e in 0 ..< g.m {
		u := g.edge_u[e]
		v := g.edge_v[e]
		if ws.pos[u] > ws.pos[v] {
			fas_count += 1
			fas_weight += i64(g.edge_w[e])
			h = fnv_mix_u64(h, u64(e))
		} else {
			ws.kahn_in[v] += 1
		}
	}

	// Kahn's topological verification on remaining forward edges
	qh: i32 = 0
	qt: i32 = 0
	for i in 0 ..< n {
		if ws.kahn_in[i] == 0 {
			ws.kahn_q[qt] = i
			qt += 1
		}
	}
	for qh < qt {
		u := ws.kahn_q[qh]
		qh += 1
		e := g.out_head[u]
		for e != -1 {
			v := g.edge_v[e]
			if ws.pos[u] < ws.pos[v] {
				ws.kahn_in[v] -= 1
				if ws.kahn_in[v] == 0 {
					ws.kahn_q[qt] = v
					qt += 1
				}
			}
			e = g.out_next[e]
		}
	}

	for i in 0 ..< n {
		h = fnv_mix_u64(h, u64(ws.order[i]))
	}

	return EadesResult{
		fas_edges   = fas_count,
		fas_weight  = fas_weight,
		total_edges = g.m,
		dag_valid   = (qt == n),
		digest      = h,
	}
}
