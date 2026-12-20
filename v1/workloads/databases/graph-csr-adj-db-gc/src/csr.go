package main

const (
	NumVertices = 1024
	NumEdges    = 8192
)

type VertexProp struct {
	Kind   uint8
	Region uint8
	Score  uint32
}

type RawEdge struct {
	Src      uint32
	Dst      uint32
	EdgeType uint8
	Weight   uint16
	Ts       uint32
}

type CSRGraph struct {
	VProps     [NumVertices]VertexProp
	RowOffsets [NumVertices + 1]uint32
	InDegree   [NumVertices]uint32
	Dst        [NumEdges]uint32
	EdgeType   [NumEdges]uint8
	Weight     [NumEdges]uint16
	Ts         [NumEdges]uint32
}

var gCursor [NumVertices]uint32

func buildCSR(g *CSRGraph, raw *[NumEdges]RawEdge) {
	for i := 0; i < NumVertices; i++ {
		g.RowOffsets[i] = 0
		g.InDegree[i] = 0
	}
	g.RowOffsets[NumVertices] = 0

	// Pass 1: out-degree & in-degree counts
	for i := 0; i < NumEdges; i++ {
		u := raw[i].Src
		v := raw[i].Dst
		g.RowOffsets[u+1]++
		g.InDegree[v]++
	}

	// Prefix sum
	for i := 0; i < NumVertices; i++ {
		g.RowOffsets[i+1] += g.RowOffsets[i]
		gCursor[i] = g.RowOffsets[i]
	}

	// Pass 2: scatter into CSR arrays
	for i := 0; i < NumEdges; i++ {
		u := raw[i].Src
		pos := gCursor[u]
		gCursor[u] = pos + 1
		g.Dst[pos] = raw[i].Dst
		g.EdgeType[pos] = raw[i].EdgeType
		g.Weight[pos] = raw[i].Weight
		g.Ts[pos] = raw[i].Ts
	}

	// Sort each vertex's adjacency list by (Dst ASC, EdgeType ASC, Weight DESC)
	for u := 0; u < NumVertices; u++ {
		lo := int(g.RowOffsets[u])
		hi := int(g.RowOffsets[u+1])
		sortAdjRange(g, lo, hi)
	}
}

func lessEdge(g *CSRGraph, a, b int) bool {
	if g.Dst[a] != g.Dst[b] {
		return g.Dst[a] < g.Dst[b]
	}
	if g.EdgeType[a] != g.EdgeType[b] {
		return g.EdgeType[a] < g.EdgeType[b]
	}
	return g.Weight[a] > g.Weight[b]
}

func swapEdge(g *CSRGraph, a, b int) {
	g.Dst[a], g.Dst[b] = g.Dst[b], g.Dst[a]
	g.EdgeType[a], g.EdgeType[b] = g.EdgeType[b], g.EdgeType[a]
	g.Weight[a], g.Weight[b] = g.Weight[b], g.Weight[a]
	g.Ts[a], g.Ts[b] = g.Ts[b], g.Ts[a]
}

func sortAdjRange(g *CSRGraph, lo, hi int) {
	if hi-lo <= 1 {
		return
	}
	// Insertion sort on small adjacency slices (typical CSR degree ~8..32)
	if hi-lo <= 24 {
		for i := lo + 1; i < hi; i++ {
			dst := g.Dst[i]
			et := g.EdgeType[i]
			w := g.Weight[i]
			ts := g.Ts[i]
			j := i - 1
			for j >= lo {
				if g.Dst[j] < dst || (g.Dst[j] == dst && (g.EdgeType[j] < et || (g.EdgeType[j] == et && g.Weight[j] >= w))) {
					break
				}
				g.Dst[j+1] = g.Dst[j]
				g.EdgeType[j+1] = g.EdgeType[j]
				g.Weight[j+1] = g.Weight[j]
				g.Ts[j+1] = g.Ts[j]
				j--
			}
			g.Dst[j+1] = dst
			g.EdgeType[j+1] = et
			g.Weight[j+1] = w
			g.Ts[j+1] = ts
		}
		return
	}
	// Quicksort fallback for hub vertices
	mid := lo + (hi-lo)/2
	swapEdge(g, mid, hi-1)
	pivot := hi - 1
	store := lo
	for i := lo; i < hi-1; i++ {
		if lessEdge(g, i, pivot) {
			swapEdge(g, i, store)
			store++
		}
	}
	swapEdge(g, store, pivot)
	sortAdjRange(g, lo, store)
	sortAdjRange(g, store+1, hi)
}
