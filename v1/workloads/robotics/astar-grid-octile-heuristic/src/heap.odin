package main

// 4-ary Min-Heap keyed by (f_score, tie_h) with O(1) index lookup for decrease-key.
HeapNode :: struct {
	f_score: u32,
	tie_h:   u32,
	cell:    i32,
}

QuaternaryHeap :: struct {
	nodes: [GRID_N]HeapNode,
	pos:   [GRID_N]i32, // heap index for each cell, or -1 if not in heap
	size:  i32,
}

heap_less :: proc "contextless" (a, b: HeapNode) -> bool {
	if a.f_score != b.f_score do return a.f_score < b.f_score
	if a.tie_h != b.tie_h do return a.tie_h < b.tie_h
	return a.cell < b.cell
}

heap_swap :: proc "contextless" (h: ^QuaternaryHeap, i, j: i32) {
	ni := h.nodes[i]
	nj := h.nodes[j]
	h.nodes[i] = nj
	h.nodes[j] = ni
	h.pos[nj.cell] = i
	h.pos[ni.cell] = j
}

heap_sift_up :: proc "contextless" (h: ^QuaternaryHeap, idx_in: i32) {
	idx := idx_in
	for idx > 0 {
		parent := (idx - 1) >> 2
		if heap_less(h.nodes[idx], h.nodes[parent]) {
			heap_swap(h, idx, parent)
			idx = parent
		} else {
			break
		}
	}
}

heap_sift_down :: proc "contextless" (h: ^QuaternaryHeap, idx_in: i32) {
	idx := idx_in
	n := h.size
	for {
		first_child := (idx << 2) + 1
		if first_child >= n do break

		best := first_child
		end := first_child + 4
		if end > n do end = n
		for c := first_child + 1; c < end; c += 1 {
			if heap_less(h.nodes[c], h.nodes[best]) {
				best = c
			}
		}

		if heap_less(h.nodes[best], h.nodes[idx]) {
			heap_swap(h, idx, best)
			idx = best
		} else {
			break
		}
	}
}

heap_push_or_decrease :: proc "contextless" (h: ^QuaternaryHeap, cell: i32, f_score, tie_h: u32) {
	p := h.pos[cell]
	if p >= 0 {
		h.nodes[p].f_score = f_score
		h.nodes[p].tie_h = tie_h
		heap_sift_up(h, p)
	} else {
		idx := h.size
		h.size += 1
		h.nodes[idx] = HeapNode{f_score = f_score, tie_h = tie_h, cell = cell}
		h.pos[cell] = idx
		heap_sift_up(h, idx)
	}
}

heap_pop :: proc "contextless" (h: ^QuaternaryHeap) -> HeapNode {
	top := h.nodes[0]
	h.pos[top.cell] = -1
	h.size -= 1
	if h.size > 0 {
		last := h.nodes[h.size]
		h.nodes[0] = last
		h.pos[last.cell] = 0
		heap_sift_down(h, 0)
	}
	return top
}
