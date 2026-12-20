package main

MAX_VERTS :: 2048

VertexNode :: struct {
	x, y:     f64,
	area:     f64,
	prev:     i32,
	next:     i32,
	heap_idx: i32,
	removed:  bool,
}

VWSimplifier :: struct {
	nodes:     [MAX_VERTS]VertexNode,
	heap:      [MAX_VERTS]i32,
	heap_len:  i32,
	n_verts:   i32,
	remaining: i32,
	closed:    bool,
}

abs_f64 :: proc "contextless" (v: f64) -> f64 {
	return v < 0 ? -v : v
}

max_f64 :: proc "contextless" (a, b: f64) -> f64 {
	return a > b ? a : b
}

triangle_area :: proc "contextless" (a, b, c: VertexNode) -> f64 {
	return 0.5 * abs_f64((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x))
}

heap_swap :: proc "contextless" (vw: ^VWSimplifier, i, j: i32) {
	vi := vw.heap[i]
	vj := vw.heap[j]
	vw.heap[i] = vj
	vw.heap[j] = vi
	vw.nodes[vi].heap_idx = j
	vw.nodes[vj].heap_idx = i
}

heap_sift_up :: proc "contextless" (vw: ^VWSimplifier, idx: i32) {
	i := idx
	for i > 0 {
		p := (i - 1) >> 1
		if vw.nodes[vw.heap[i]].area < vw.nodes[vw.heap[p]].area {
			heap_swap(vw, i, p)
			i = p
		} else {
			break
		}
	}
}

heap_sift_down :: proc "contextless" (vw: ^VWSimplifier, idx: i32) {
	i := idx
	for {
		l := 2 * i + 1
		if l >= vw.heap_len {
			break
		}
		r := l + 1
		best := l
		if r < vw.heap_len && vw.nodes[vw.heap[r]].area < vw.nodes[vw.heap[l]].area {
			best = r
		}
		if vw.nodes[vw.heap[best]].area < vw.nodes[vw.heap[i]].area {
			heap_swap(vw, i, best)
			i = best
		} else {
			break
		}
	}
}

heap_push :: proc "contextless" (vw: ^VWSimplifier, v_idx: i32) {
	pos := vw.heap_len
	vw.heap[pos] = v_idx
	vw.nodes[v_idx].heap_idx = pos
	vw.heap_len += 1
	heap_sift_up(vw, pos)
}

heap_pop :: proc "contextless" (vw: ^VWSimplifier) -> i32 {
	top := vw.heap[0]
	vw.nodes[top].heap_idx = -1
	vw.heap_len -= 1
	if vw.heap_len > 0 {
		last := vw.heap[vw.heap_len]
		vw.heap[0] = last
		vw.nodes[last].heap_idx = 0
		heap_sift_down(vw, 0)
	}
	return top
}

heap_update :: proc "contextless" (vw: ^VWSimplifier, v_idx: i32, new_area: f64) {
	hi := vw.nodes[v_idx].heap_idx
	if hi < 0 {
		return
	}
	old_area := vw.nodes[v_idx].area
	vw.nodes[v_idx].area = new_area
	if new_area < old_area {
		heap_sift_up(vw, hi)
	} else if new_area > old_area {
		heap_sift_down(vw, hi)
	}
}

vw_init :: proc "contextless" (vw: ^VWSimplifier, xs, ys: []f64, count: i32, closed: bool) {
	n := count
	if n > MAX_VERTS do n = MAX_VERTS
	vw.n_verts = n
	vw.remaining = n
	vw.heap_len = 0
	vw.closed = closed

	for i: i32 = 0; i < n; i += 1 {
		vw.nodes[i] = VertexNode{
			x        = xs[i],
			y        = ys[i],
			area     = 1e30,
			prev     = i - 1,
			next     = i + 1,
			heap_idx = -1,
			removed  = false,
		}
	}

	if closed && n >= 3 {
		vw.nodes[0].prev = n - 1
		vw.nodes[n - 1].next = 0
		for i: i32 = 0; i < n; i += 1 {
			p := vw.nodes[i].prev
			nx := vw.nodes[i].next
			vw.nodes[i].area = triangle_area(vw.nodes[p], vw.nodes[i], vw.nodes[nx])
			heap_push(vw, i)
		}
	} else if n >= 3 {
		vw.nodes[n - 1].next = -1
		for i: i32 = 1; i < n - 1; i += 1 {
			vw.nodes[i].area = triangle_area(vw.nodes[i - 1], vw.nodes[i], vw.nodes[i + 1])
			heap_push(vw, i)
		}
	}
}

SimplifyResult :: struct {
	removed_count:  i32,
	max_eff_area:   f64,
	monotonic_ok:   bool,
}

vw_simplify :: proc "contextless" (vw: ^VWSimplifier, target_count: i32, area_threshold: f64) -> SimplifyResult {
	min_verts := i32(vw.closed ? 3 : 2)
	goal := target_count
	if goal < min_verts do goal = min_verts

	max_eff: f64 = 0.0
	last_eff: f64 = 0.0
	removed: i32 = 0
	mono_ok := true

	for vw.remaining > goal && vw.heap_len > 0 {
		top := vw.heap[0]
		if area_threshold > 0.0 && vw.nodes[top].area > area_threshold {
			break
		}
		v := heap_pop(vw)
		eff := vw.nodes[v].area
		if eff < last_eff - 1e-12 {
			mono_ok = false
		}
		if eff < max_eff {
			eff = max_eff
		}
		max_eff = eff
		last_eff = eff
		vw.nodes[v].area = eff
		vw.nodes[v].removed = true
		vw.remaining -= 1
		removed += 1

		p := vw.nodes[v].prev
		nx := vw.nodes[v].next
		if p != -1 {
			vw.nodes[p].next = nx
		}
		if nx != -1 {
			vw.nodes[nx].prev = p
		}

		if p != -1 && vw.nodes[p].heap_idx != -1 {
			pp := vw.nodes[p].prev
			pn := vw.nodes[p].next
			if pp != -1 && pn != -1 {
				a := max_f64(triangle_area(vw.nodes[pp], vw.nodes[p], vw.nodes[pn]), max_eff)
				heap_update(vw, p, a)
			}
		}
		if nx != -1 && vw.nodes[nx].heap_idx != -1 {
			np := vw.nodes[nx].prev
			nn := vw.nodes[nx].next
			if np != -1 && nn != -1 {
				a := max_f64(triangle_area(vw.nodes[np], vw.nodes[nx], vw.nodes[nn]), max_eff)
				heap_update(vw, nx, a)
			}
		}
	}

	return SimplifyResult{
		removed_count = removed,
		max_eff_area  = max_eff,
		monotonic_ok  = mono_ok,
	}
}

vw_collect :: proc "contextless" (vw: ^VWSimplifier, out_x, out_y: []f64) -> i32 {
	start: i32 = -1
	for i: i32 = 0; i < vw.n_verts; i += 1 {
		if !vw.nodes[i].removed {
			start = i
			break
		}
	}
	if start < 0 {
		return 0
	}

	count: i32 = 0
	cur := start
	for cur != -1 && count < vw.n_verts {
		out_x[count] = vw.nodes[cur].x
		out_y[count] = vw.nodes[cur].y
		count += 1
		cur = vw.nodes[cur].next
		if vw.closed && cur == start {
			break
		}
	}
	return count
}
