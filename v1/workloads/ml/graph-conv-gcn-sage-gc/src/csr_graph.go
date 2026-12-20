package main

import (
	"math"
)

const (
	MaxNodes = 256
	MaxEdges = 8192
)

type CSRGraph struct {
	NumNodes int
	NumEdges int
	RowPtr   [MaxNodes + 1]int32
	ColIdx   [MaxEdges]int32
	NormW    [MaxEdges]float64
	Degree   [MaxNodes]int32
	InvSqrtD [MaxNodes]float64
}

type EdgePair struct {
	U int32
	V int32
}

func (g *CSRGraph) BuildFromEdges(numNodes int, edges []EdgePair) {
	g.NumNodes = numNodes
	for i := 0; i <= numNodes; i++ {
		g.RowPtr[i] = 0
	}
	for i := 0; i < numNodes; i++ {
		g.Degree[i] = 0
	}

	// Count degrees including self-loops
	for i := 0; i < len(edges); i++ {
		g.Degree[edges[i].U]++
	}
	for u := 0; u < numNodes; u++ {
		g.Degree[u]++ // self-loop
	}

	var acc int32
	for u := 0; u < numNodes; u++ {
		g.RowPtr[u] = acc
		acc += g.Degree[u]
		g.InvSqrtD[u] = 1.0 / math.Sqrt(float64(g.Degree[u]))
	}
	g.RowPtr[numNodes] = acc
	g.NumEdges = int(acc)

	var cursor [MaxNodes]int32
	for u := 0; u < numNodes; u++ {
		cursor[u] = g.RowPtr[u]
	}

	// Insert self-loops first, then directed edges
	for u := 0; u < numNodes; u++ {
		pos := cursor[u]
		g.ColIdx[pos] = int32(u)
		cursor[u] = pos + 1
	}
	for i := 0; i < len(edges); i++ {
		u := edges[i].U
		v := edges[i].V
		pos := cursor[u]
		g.ColIdx[pos] = v
		cursor[u] = pos + 1
	}

	// Sort each adjacency row for canonical ordering and compute symmetric D^-0.5 A D^-0.5 weights
	for u := 0; u < numNodes; u++ {
		s := int(g.RowPtr[u])
		e := int(g.RowPtr[u+1])
		for i := s + 1; i < e; i++ {
			key := g.ColIdx[i]
			j := i - 1
			for j >= s && g.ColIdx[j] > key {
				g.ColIdx[j+1] = g.ColIdx[j]
				j--
			}
			g.ColIdx[j+1] = key
		}
		invU := g.InvSqrtD[u]
		for k := s; k < e; k++ {
			v := g.ColIdx[k]
			g.NormW[k] = invU * g.InvSqrtD[v]
		}
	}
}

// VerifySymmetricNorm verifies that for every node u, sum_v (NormW[u,v] * sqrt(deg[v]/deg[u])) == 1.0
func (g *CSRGraph) VerifySymmetricNorm() bool {
	for u := 0; u < g.NumNodes; u++ {
		s := int(g.RowPtr[u])
		e := int(g.RowPtr[u+1])
		sqrtDu := math.Sqrt(float64(g.Degree[u]))
		acc := 0.0
		for k := s; k < e; k++ {
			v := g.ColIdx[k]
			acc += g.NormW[k] * math.Sqrt(float64(g.Degree[v])) / sqrtDu
		}
		if math.Abs(acc-1.0) > 1e-9 {
			return false
		}
	}
	return true
}
