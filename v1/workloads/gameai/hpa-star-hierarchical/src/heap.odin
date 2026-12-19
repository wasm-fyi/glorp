package main

MAX_HEAP_CAP :: 16384

HeapItem :: struct {
	node: i32,
	f:    i32,
}

MinHeap :: struct {
	items: [MAX_HEAP_CAP]HeapItem,
	len:   i32,
}

heap_clear :: proc "contextless" (h: ^MinHeap) {
	h.len = 0
}

heap_push :: proc "contextless" (h: ^MinHeap, node: i32, f: i32) {
	if h.len >= MAX_HEAP_CAP do return
	idx := h.len
	h.len += 1
	for idx > 0 {
		parent := (idx - 1) >> 1
		if h.items[parent].f <= f do break
		h.items[idx] = h.items[parent]
		idx = parent
	}
	h.items[idx] = HeapItem{node = node, f = f}
}

heap_pop :: proc "contextless" (h: ^MinHeap) -> (HeapItem, bool) {
	if h.len <= 0 do return HeapItem{}, false
	top := h.items[0]
	h.len -= 1
	if h.len > 0 {
		last := h.items[h.len]
		idx: i32 = 0
		for {
			left := (idx << 1) + 1
			if left >= h.len do break
			right := left + 1
			best := left
			if right < h.len && h.items[right].f < h.items[left].f {
				best = right
			}
			if last.f <= h.items[best].f do break
			h.items[idx] = h.items[best]
			idx = best
		}
		h.items[idx] = last
	}
	return top, true
}
