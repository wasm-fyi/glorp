package main

import (
	"container/heap"
	"sort"
)

type SearchNode struct {
	Map1To2 [maxAtoms]int8
	Used2   [maxAtoms]bool
	Depth   int
	G       int
	H       int
	F       int
	Seq     uint32
}

type SearchHeap []SearchNode

func (h SearchHeap) Len() int { return len(h) }
func (h SearchHeap) Less(i, j int) bool {
	if h[i].F != h[j].F {
		return h[i].F < h[j].F
	}
	if h[i].Depth != h[j].Depth {
		return h[i].Depth > h[j].Depth
	}
	return h[i].Seq < h[j].Seq
}
func (h SearchHeap) Swap(i, j int) { h[i], h[j] = h[j], h[i] }
func (h *SearchHeap) Push(x any)   { *h = append(*h, x.(SearchNode)) }
func (h *SearchHeap) Pop() any {
	old := *h
	n := len(old)
	x := old[n-1]
	*h = old[:n-1]
	return x
}

type GedResult struct {
	ExactGED     int
	InitLower    int
	InitUpper    int
	NodesPopped  int
	NodesPushed  int
	PrunedCount  int
	Verified     bool
	MappingHash  uint64
}

type GedEngine struct {
	BS   BipartiteScratch
	PQ   SearchHeap
	Order [maxAtoms]int
}

func (eng *GedEngine) computeVertexOrder(g1 *MolGraph) {
	ord := eng.Order[:g1.N]
	for i := 0; i < g1.N; i++ {
		ord[i] = i
	}
	sort.Slice(ord, func(i, j int) bool {
		di := g1.Deg[ord[i]]
		dj := g1.Deg[ord[j]]
		if di != dj {
			return di > dj
		}
		return ord[i] < ord[j]
	})
}

func incrementalAssignCost(
	cm CostModel,
	g1, g2 *MolGraph,
	order *[maxAtoms]int,
	depth int,
	map1to2 *[maxAtoms]int8,
	u1, u2 int,
) int {
	var delta int
	if u2 < 0 {
		delta = cm.NodeDel
	} else {
		delta = atomSubCost(cm, g1.Atoms[u1], g2.Atoms[u2])
	}

	for pk := 0; pk < depth; pk++ {
		pu := order[pk]
		pv := int(map1to2[pu])
		b1 := g1.Bonds[u1][pu]
		if u2 < 0 || pv < 0 {
			if b1 != 0 {
				delta += cm.EdgeDel
			}
		} else {
			delta += bondSubCost(cm, b1, g2.Bonds[u2][pv])
		}
	}
	return delta
}

func remainingInsertCost(cm CostModel, g1, g2 *MolGraph, map1to2 *[maxAtoms]int8, used2 *[maxAtoms]bool) int {
	var inv2 [maxAtoms]int8
	for v := 0; v < g2.N; v++ {
		inv2[v] = -1
	}
	for u := 0; u < g1.N; u++ {
		if map1to2[u] >= 0 {
			inv2[map1to2[u]] = int8(u)
		}
	}
	extra := 0
	for v := 0; v < g2.N; v++ {
		if !used2[v] {
			extra += cm.NodeIns
		}
	}
	for v1 := 0; v1 < g2.N; v1++ {
		for v2 := v1 + 1; v2 < g2.N; v2++ {
			if g2.Bonds[v1][v2] != 0 && (inv2[v1] < 0 || inv2[v2] < 0) {
				extra += cm.EdgeIns
			}
		}
	}
	return extra
}

func (eng *GedEngine) SolveExactGED(cm CostModel, g1, g2 *MolGraph) GedResult {
	eng.computeVertexOrder(g1)
	eng.PQ = eng.PQ[:0]

	var root SearchNode
	for i := 0; i < maxAtoms; i++ {
		root.Map1To2[i] = -1
		root.Used2[i] = false
	}
	root.Depth = 0
	root.G = 0
	root.H = riesenBunkeLowerBound(&eng.BS, cm, g1, g2, &eng.Order, 0, &root.Map1To2, &root.Used2)
	root.F = root.H
	root.Seq = 0

	// Construct initial upper bound from root Hungarian assignment
	var initMap [maxAtoms]int8
	for i := 0; i < g1.N; i++ {
		u := eng.Order[i]
		m := eng.BS.MainHW.Match[i]
		if m < g2.N {
			initMap[u] = int8(m)
		} else {
			initMap[u] = -1
		}
	}
	bestUpper := evaluateCompleteMapping(cm, g1, g2, &initMap)
	bestMap := initMap

	var res GedResult
	res.InitLower = root.H
	res.InitUpper = bestUpper

	seqCounter := uint32(1)
	heap.Push(&eng.PQ, root)
	res.NodesPushed = 1

	const maxExpanded = 18000

	for len(eng.PQ) > 0 && res.NodesPopped < maxExpanded {
		cur := heap.Pop(&eng.PQ).(SearchNode)
		res.NodesPopped++

		if cur.F >= bestUpper {
			res.PrunedCount++
			continue
		}

		if cur.Depth == g1.N {
			totalCost := cur.G + remainingInsertCost(cm, g1, g2, &cur.Map1To2, &cur.Used2)
			if totalCost < bestUpper {
				bestUpper = totalCost
				bestMap = cur.Map1To2
			}
			continue
		}

		u1 := eng.Order[cur.Depth]
		nextDepth := cur.Depth + 1

		// Branch 1: Substitute u1 -> v2 for each unused v2 in g2
		for v2 := 0; v2 < g2.N; v2++ {
			if cur.Used2[v2] {
				continue
			}
			child := cur
			child.Depth = nextDepth
			child.Map1To2[u1] = int8(v2)
			child.Used2[v2] = true
			child.G = cur.G + incrementalAssignCost(cm, g1, g2, &eng.Order, cur.Depth, &cur.Map1To2, u1, v2)
			if nextDepth == g1.N {
				child.H = remainingInsertCost(cm, g1, g2, &child.Map1To2, &child.Used2)
			} else {
				child.H = riesenBunkeLowerBound(&eng.BS, cm, g1, g2, &eng.Order, nextDepth, &child.Map1To2, &child.Used2)
			}
			child.F = child.G + child.H
			if child.F < bestUpper {
				if nextDepth == g1.N {
					bestUpper = child.F
					bestMap = child.Map1To2
				} else {
					child.Seq = seqCounter
					seqCounter++
					heap.Push(&eng.PQ, child)
					res.NodesPushed++
				}
			} else {
				res.PrunedCount++
			}
		}

		// Branch 2: Delete u1 (u1 -> -1)
		delChild := cur
		delChild.Depth = nextDepth
		delChild.Map1To2[u1] = -1
		delChild.G = cur.G + incrementalAssignCost(cm, g1, g2, &eng.Order, cur.Depth, &cur.Map1To2, u1, -1)
		if nextDepth == g1.N {
			delChild.H = remainingInsertCost(cm, g1, g2, &delChild.Map1To2, &delChild.Used2)
		} else {
			delChild.H = riesenBunkeLowerBound(&eng.BS, cm, g1, g2, &eng.Order, nextDepth, &delChild.Map1To2, &delChild.Used2)
		}
		delChild.F = delChild.G + delChild.H
		if delChild.F < bestUpper {
			if nextDepth == g1.N {
				bestUpper = delChild.F
				bestMap = delChild.Map1To2
			} else {
				delChild.Seq = seqCounter
				seqCounter++
				heap.Push(&eng.PQ, delChild)
				res.NodesPushed++
			}
		} else {
			res.PrunedCount++
		}
	}

	verifiedCost := evaluateCompleteMapping(cm, g1, g2, &bestMap)
	res.ExactGED = bestUpper
	res.Verified = (verifiedCost == bestUpper) && (res.InitLower <= bestUpper)

	var h uint64 = 14695981039346656037
	for i := 0; i < g1.N; i++ {
		h ^= uint64(uint8(bestMap[i]))
		h *= 1099511628211
	}
	res.MappingHash = h
	return res
}
