package main

MAX_HEAP :: 16384

HeapEntry :: struct {
	idx:   i32,
	fCost: i32,
	gCost: i32,
}

MinHeap :: struct {
	data: [MAX_HEAP]HeapEntry,
	size: i32,
}

heap_reset :: proc "contextless" (h: ^MinHeap) {
	h.size = 0
}

heap_less :: #force_inline proc "contextless" (a, b: HeapEntry) -> bool {
	if a.fCost != b.fCost {
		return a.fCost < b.fCost
	}
	// Tie-break on higher gCost to expand deeper along optimal frontier
	return a.gCost > b.gCost
}

heap_push :: proc "contextless" (h: ^MinHeap, e: HeapEntry) {
	if h.size >= MAX_HEAP {
		return
	}
	i := h.size
	h.size += 1
	for i > 0 {
		p := (i - 1) >> 1
		if !heap_less(e, h.data[p]) {
			break
		}
		h.data[i] = h.data[p]
		i = p
	}
	h.data[i] = e
}

heap_pop :: proc "contextless" (h: ^MinHeap) -> HeapEntry {
	top := h.data[0]
	h.size -= 1
	if h.size > 0 {
		last := h.data[h.size]
		i: i32 = 0
		for {
			l := (i << 1) + 1
			if l >= h.size {
				break
			}
			r := l + 1
			best := l
			if r < h.size && heap_less(h.data[r], h.data[l]) {
				best = r
			}
			if !heap_less(h.data[best], last) {
				break
			}
			h.data[i] = h.data[best]
			i = best
		}
		h.data[i] = last
	}
	return top
}
