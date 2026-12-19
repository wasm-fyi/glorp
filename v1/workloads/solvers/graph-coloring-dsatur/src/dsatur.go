package main

import (
	"container/heap"
	"math/bits"
	"sort"
)

type satEntry struct {
	sat    int
	deg    int
	vertex int
}

// SatHeap is a container/heap max-heap prioritizing highest saturation degree,
// breaking ties by highest vertex degree, then smallest vertex index.
type SatHeap struct {
	items []satEntry
}

func (h SatHeap) Len() int { return len(h.items) }
func (h SatHeap) Less(i, j int) bool {
	a, b := h.items[i], h.items[j]
	if a.sat != b.sat {
		return a.sat > b.sat
	}
	if a.deg != b.deg {
		return a.deg > b.deg
	}
	return a.vertex < b.vertex
}
func (h SatHeap) Swap(i, j int) { h.items[i], h.items[j] = h.items[j], h.items[i] }
func (h *SatHeap) Push(x any)   { h.items = append(h.items, x.(satEntry)) }
func (h *SatHeap) Pop() any {
	n := len(h.items)
	x := h.items[n-1]
	h.items = h.items[:n-1]
	return x
}

type DSATURWorkspace struct {
	Color         [MaxV]int
	BestColor     [MaxV]int
	SatMask       [MaxV]uint64
	SatDeg        [MaxV]int
	NeighColCount [MaxV][MaxColors]int16
	Order         [MaxV]int
	Clique        [MaxV]int
	Heap          SatHeap
	BestK         int
	LowerBound    int
	NodesVisited  uint64
	NodeLimit     uint64
	TimedOut      bool
	Tabu          TabuColWorkspace
}

// GreedyDSATUR builds an initial feasible coloring using a container/heap saturation queue.
func (ds *DSATURWorkspace) GreedyDSATUR(g *Graph) int {
	for i := 0; i < g.N; i++ {
		ds.Color[i] = -1
		ds.SatMask[i] = 0
		ds.SatDeg[i] = 0
	}

	ds.Heap.items = ds.Heap.items[:0]
	for i := 0; i < g.N; i++ {
		ds.Heap.items = append(ds.Heap.items, satEntry{
			sat:    0,
			deg:    int(g.Deg[i]),
			vertex: i,
		})
	}
	heap.Init(&ds.Heap)

	maxUsed := -1
	colored := 0
	for colored < g.N && ds.Heap.Len() > 0 {
		ent := heap.Pop(&ds.Heap).(satEntry)
		v := ent.vertex
		if ds.Color[v] >= 0 || ent.sat != ds.SatDeg[v] {
			continue
		}
		usedMask := ds.SatMask[v]
		c := bits.TrailingZeros64(^usedMask)
		if c >= MaxColors {
			c = MaxColors - 1
		}
		ds.Color[v] = c
		if c > maxUsed {
			maxUsed = c
		}
		colored++

		cBit := uint64(1) << uint(c)
		deg := int(g.Deg[v])
		for idx := 0; idx < deg; idx++ {
			u := int(g.Adj[v][idx])
			if ds.Color[u] < 0 && (ds.SatMask[u]&cBit) == 0 {
				ds.SatMask[u] |= cBit
				ds.SatDeg[u]++
				heap.Push(&ds.Heap, satEntry{
					sat:    ds.SatDeg[u],
					deg:    int(g.Deg[u]),
					vertex: u,
				})
			}
		}
	}
	return maxUsed + 1
}

// findInitialClique finds a strong greedy clique using degree ordering and bitset intersection.
func (ds *DSATURWorkspace) findInitialClique(g *Graph) int {
	for i := 0; i < g.N; i++ {
		ds.Order[i] = i
	}
	sort.Slice(ds.Order[:g.N], func(i, j int) bool {
		di, dj := g.Deg[ds.Order[i]], g.Deg[ds.Order[j]]
		if di != dj {
			return di > dj
		}
		return ds.Order[i] < ds.Order[j]
	})

	bestLen := 0
	var cand [MaxV]int
	starts := g.N
	if starts > 16 {
		starts = 16
	}
	for s := 0; s < starts; s++ {
		seedV := ds.Order[s]
		candLen := 1
		cand[0] = seedV
		c0, c1 := g.AdjBit[seedV][0], g.AdjBit[seedV][1]
		for j := 0; j < g.N; j++ {
			v := ds.Order[j]
			if v == seedV {
				continue
			}
			if (c0&(uint64(1)<<uint(v&63)) != 0 && v < 64) || (c1&(uint64(1)<<uint(v&63)) != 0 && v >= 64) {
				cand[candLen] = v
				candLen++
				c0 &= g.AdjBit[v][0]
				c1 &= g.AdjBit[v][1]
			}
		}
		if candLen > bestLen {
			bestLen = candLen
			for k := 0; k < candLen; k++ {
				ds.Clique[k] = cand[k]
			}
		}
	}
	return bestLen
}

func (ds *DSATURWorkspace) assignVertex(g *Graph, v, c int) {
	ds.Color[v] = c
	cBit := uint64(1) << uint(c)
	deg := int(g.Deg[v])
	for idx := 0; idx < deg; idx++ {
		u := int(g.Adj[v][idx])
		if ds.NeighColCount[u][c] == 0 {
			ds.SatMask[u] |= cBit
			ds.SatDeg[u]++
		}
		ds.NeighColCount[u][c]++
	}
}

func (ds *DSATURWorkspace) unassignVertex(g *Graph, v, c int) {
	ds.Color[v] = -1
	cBit := uint64(1) << uint(c)
	deg := int(g.Deg[v])
	for idx := 0; idx < deg; idx++ {
		u := int(g.Adj[v][idx])
		ds.NeighColCount[u][c]--
		if ds.NeighColCount[u][c] == 0 {
			ds.SatMask[u] &^= cBit
			ds.SatDeg[u]--
		}
	}
}

func (ds *DSATURWorkspace) selectNextVertex(g *Graph) int {
	bestV := -1
	bestSat := -1
	bestDeg := -1
	for v := 0; v < g.N; v++ {
		if ds.Color[v] >= 0 {
			continue
		}
		s := ds.SatDeg[v]
		d := int(g.Deg[v])
		if s > bestSat || (s == bestSat && d > bestDeg) {
			bestSat = s
			bestDeg = d
			bestV = v
		}
	}
	return bestV
}

func (ds *DSATURWorkspace) bnb(g *Graph, coloredCount, maxUsed int) {
	if ds.TimedOut || ds.BestK <= ds.LowerBound {
		return
	}
	ds.NodesVisited++
	if ds.NodesVisited >= ds.NodeLimit {
		ds.TimedOut = true
		return
	}
	if coloredCount == g.N {
		k := maxUsed + 1
		if k < ds.BestK {
			ds.BestK = k
			for i := 0; i < g.N; i++ {
				ds.BestColor[i] = ds.Color[i]
			}
		}
		return
	}

	v := ds.selectNextVertex(g)
	if v < 0 {
		return
	}

	// Symmetry-breaking upper color index: cannot exceed maxUsed+1 and must beat BestK
	limit := maxUsed + 1
	if limit >= ds.BestK-1 {
		limit = ds.BestK - 2
	}
	if limit < 0 {
		return
	}

	forbidden := ds.SatMask[v]
	for c := 0; c <= limit; c++ {
		if (forbidden & (uint64(1) << uint(c))) != 0 {
			continue
		}
		nextMax := maxUsed
		if c > nextMax {
			nextMax = c
		}
		ds.assignVertex(g, v, c)
		ds.bnb(g, coloredCount+1, nextMax)
		ds.unassignVertex(g, v, c)
		if ds.BestK <= ds.LowerBound || ds.TimedOut {
			return
		}
	}
}

// SolveChromaticNumber computes greedy DSATUR, tightens UB via TabuCol+Kempe chains,
// and runs exact DSATUR branch-and-bound seeded by a maximum-clique lower bound.
func (ds *DSATURWorkspace) SolveChromaticNumber(g *Graph, tabuIters int, bnbNodeLimit uint64, seed uint64) int {
	greedyK := ds.GreedyDSATUR(g)
	tabuK := ds.Tabu.MinimizeColorsTabuCol(g, ds.Color[:g.N], greedyK, tabuIters, seed)

	ds.BestK = tabuK
	for i := 0; i < g.N; i++ {
		ds.BestColor[i] = ds.Tabu.BestColor[i]
	}

	cliqueLen := ds.findInitialClique(g)
	ds.LowerBound = cliqueLen
	if ds.BestK <= ds.LowerBound {
		return ds.BestK
	}

	// Reset DSATUR BnB state and pre-color initial clique
	for i := 0; i < g.N; i++ {
		ds.Color[i] = -1
		ds.SatMask[i] = 0
		ds.SatDeg[i] = 0
		for c := 0; c < MaxColors; c++ {
			ds.NeighColCount[i][c] = 0
		}
	}
	ds.NodesVisited = 0
	ds.NodeLimit = bnbNodeLimit
	ds.TimedOut = false

	for i := 0; i < cliqueLen; i++ {
		ds.assignVertex(g, ds.Clique[i], i)
	}
	ds.bnb(g, cliqueLen, cliqueLen-1)
	return ds.BestK
}
