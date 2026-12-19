package main

const MaxDijkHeap = 4096

type DijkItem struct {
	Dist int64
	Node int32
}

type DijkMinHeap struct {
	Buf [MaxDijkHeap]DijkItem
	Len int32
}

func (h *DijkMinHeap) Reset() {
	h.Len = 0
}

func (h *DijkMinHeap) Push(item DijkItem) {
	if h.Len >= MaxDijkHeap {
		return
	}
	i := h.Len
	h.Len++
	h.Buf[i] = item
	for i > 0 {
		p := (i - 1) >> 1
		if h.Buf[i].Dist < h.Buf[p].Dist || (h.Buf[i].Dist == h.Buf[p].Dist && h.Buf[i].Node < h.Buf[p].Node) {
			h.Buf[i], h.Buf[p] = h.Buf[p], h.Buf[i]
			i = p
		} else {
			break
		}
	}
}

func (h *DijkMinHeap) Pop() DijkItem {
	top := h.Buf[0]
	h.Len--
	if h.Len > 0 {
		h.Buf[0] = h.Buf[h.Len]
		i := int32(0)
		for {
			l := (i << 1) + 1
			if l >= h.Len {
				break
			}
			best := l
			r := l + 1
			if r < h.Len && (h.Buf[r].Dist < h.Buf[l].Dist || (h.Buf[r].Dist == h.Buf[l].Dist && h.Buf[r].Node < h.Buf[l].Node)) {
				best = r
			}
			if h.Buf[best].Dist < h.Buf[i].Dist || (h.Buf[best].Dist == h.Buf[i].Dist && h.Buf[best].Node < h.Buf[i].Node) {
				h.Buf[i], h.Buf[best] = h.Buf[best], h.Buf[i]
				i = best
			} else {
				break
			}
		}
	}
	return top
}

type ReverseSPT struct {
	Dist      [MaxNodes]int64
	TreeEdge  [MaxNodes]int32
	Parent    [MaxNodes]int32
	Reachable [MaxNodes]bool
	Order     [MaxNodes]int32
	OrderLen  int32
	HeapBuf   DijkMinHeap
}

func ComputeReverseSPT(g *Graph, target int32, spt *ReverseSPT) {
	n := g.N
	for i := int32(0); i < n; i++ {
		spt.Dist[i] = InfDist
		spt.TreeEdge[i] = -1
		spt.Parent[i] = -1
		spt.Reachable[i] = false
	}
	spt.OrderLen = 0
	spt.HeapBuf.Reset()

	spt.Dist[target] = 0
	spt.HeapBuf.Push(DijkItem{Dist: 0, Node: target})

	for spt.HeapBuf.Len > 0 {
		cur := spt.HeapBuf.Pop()
		v := cur.Node
		if spt.Reachable[v] {
			continue
		}
		spt.Reachable[v] = true
		spt.Order[spt.OrderLen] = v
		spt.OrderLen++

		for idx := g.RevRow[v]; idx < g.RevRow[v+1]; idx++ {
			eIdx := g.RevIdx[idx]
			e := g.Edges[eIdx]
			u := e.U
			nd := cur.Dist + e.W
			if nd < spt.Dist[u] {
				spt.Dist[u] = nd
				spt.TreeEdge[u] = eIdx
				spt.Parent[u] = v
				spt.HeapBuf.Push(DijkItem{Dist: nd, Node: u})
			}
		}
	}
}
