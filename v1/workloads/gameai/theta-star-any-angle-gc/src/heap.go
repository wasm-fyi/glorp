package main

type MinHeap struct {
	Items [MaxNodes]int
	Pos   [MaxNodes]int
	FVal  [MaxNodes]float64
	Size  int
}

func (h *MinHeap) Reset() {
	h.Size = 0
	for i := 0; i < MaxNodes; i++ {
		h.Pos[i] = -1
	}
}

func (h *MinHeap) swap(a, b int) {
	ia := h.Items[a]
	ib := h.Items[b]
	h.Items[a] = ib
	h.Items[b] = ia
	h.Pos[ib] = a
	h.Pos[ia] = b
}

func (h *MinHeap) siftUp(idx int) {
	for idx > 0 {
		parent := (idx - 1) >> 1
		if h.FVal[h.Items[idx]] < h.FVal[h.Items[parent]] {
			h.swap(idx, parent)
			idx = parent
		} else {
			break
		}
	}
}

func (h *MinHeap) siftDown(idx int) {
	for {
		left := (idx << 1) + 1
		if left >= h.Size {
			break
		}
		best := left
		right := left + 1
		if right < h.Size && h.FVal[h.Items[right]] < h.FVal[h.Items[left]] {
			best = right
		}
		if h.FVal[h.Items[best]] < h.FVal[h.Items[idx]] {
			h.swap(idx, best)
			idx = best
		} else {
			break
		}
	}
}

func (h *MinHeap) PushOrUpdate(node int, f float64) {
	h.FVal[node] = f
	p := h.Pos[node]
	if p >= 0 {
		h.siftUp(p)
		h.siftDown(h.Pos[node])
	} else {
		idx := h.Size
		h.Items[idx] = node
		h.Pos[node] = idx
		h.Size++
		h.siftUp(idx)
	}
}

func (h *MinHeap) Pop() int {
	top := h.Items[0]
	h.Pos[top] = -1
	h.Size--
	if h.Size > 0 {
		last := h.Items[h.Size]
		h.Items[0] = last
		h.Pos[last] = 0
		h.siftDown(0)
	}
	return top
}
