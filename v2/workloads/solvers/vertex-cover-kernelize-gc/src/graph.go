package main

const (
	MaxN     = 192
	MaxDeg   = 64
	MaxEdges = 2048
	MaxTrail = 8192
)

type Edge struct {
	U int32
	V int32
}

type TrailEntry struct {
	Kind int32 // 0 = vertex deactivated, 1 = vertex added to cover
	V    int32
}

type VCGraph struct {
	N       int32
	M       int32
	Edges   [MaxEdges]Edge
	Adj     [MaxN][MaxDeg]int32
	AdjLen  [MaxN]int32
	Active  [MaxN]bool
	ActDeg  [MaxN]int32
	InCover [MaxN]bool

	// Undo trail for zero-alloc backtracking
	Trail     [MaxTrail]TrailEntry
	TrailTop  int32
	CoverSize int32

	// Reusable scratch buffers for Hopcroft-Karp & Crown kernelizer
	PairL   [MaxN]int32
	PairR   [MaxN]int32
	Dist    [MaxN]int32
	Queue   [MaxN]int32
	VisL    [MaxN]bool
	VisR    [MaxN]bool
	InIndep [MaxN]bool
	InNeigh [MaxN]bool
}

func (g *VCGraph) Reset(n int32) {
	g.N = n
	g.M = 0
	g.TrailTop = 0
	g.CoverSize = 0
	for i := int32(0); i < n; i++ {
		g.AdjLen[i] = 0
		g.Active[i] = true
		g.ActDeg[i] = 0
		g.InCover[i] = false
	}
}

func (g *VCGraph) AddEdge(u, v int32) {
	if u == v || u < 0 || v < 0 || u >= g.N || v >= g.N {
		return
	}
	// Deduplicate
	for i := int32(0); i < g.AdjLen[u]; i++ {
		if g.Adj[u][i] == v {
			return
		}
	}
	if g.AdjLen[u] >= MaxDeg || g.AdjLen[v] >= MaxDeg || g.M >= MaxEdges {
		return
	}
	g.Adj[u][g.AdjLen[u]] = v
	g.AdjLen[u]++
	g.Adj[v][g.AdjLen[v]] = u
	g.AdjLen[v]++
	g.ActDeg[u]++
	g.ActDeg[v]++
	g.Edges[g.M] = Edge{U: u, V: v}
	g.M++
}

func (g *VCGraph) RemoveVertex(v int32) {
	if !g.Active[v] {
		return
	}
	g.Active[v] = false
	g.Trail[g.TrailTop] = TrailEntry{Kind: 0, V: v}
	g.TrailTop++
	for i := int32(0); i < g.AdjLen[v]; i++ {
		u := g.Adj[v][i]
		if g.Active[u] {
			g.ActDeg[u]--
		}
	}
}

func (g *VCGraph) SelectInCover(v int32) {
	if !g.InCover[v] {
		g.InCover[v] = true
		g.CoverSize++
		g.Trail[g.TrailTop] = TrailEntry{Kind: 1, V: v}
		g.TrailTop++
	}
	g.RemoveVertex(v)
}

func (g *VCGraph) Rollback(mark int32) {
	for g.TrailTop > mark {
		g.TrailTop--
		e := g.Trail[g.TrailTop]
		if e.Kind == 0 {
			v := e.V
			g.Active[v] = true
			deg := int32(0)
			for i := int32(0); i < g.AdjLen[v]; i++ {
				u := g.Adj[v][i]
				if g.Active[u] {
					g.ActDeg[u]++
					deg++
				}
			}
			g.ActDeg[v] = deg
		} else {
			v := e.V
			if g.InCover[v] {
				g.InCover[v] = false
				g.CoverSize--
			}
		}
	}
}

func (g *VCGraph) FirstActiveNeighbor(v int32) int32 {
	for i := int32(0); i < g.AdjLen[v]; i++ {
		u := g.Adj[v][i]
		if g.Active[u] {
			return u
		}
	}
	return -1
}

func (g *VCGraph) TwoActiveNeighbors(v int32) (int32, int32) {
	u := int32(-1)
	w := int32(-1)
	for i := int32(0); i < g.AdjLen[v]; i++ {
		nb := g.Adj[v][i]
		if g.Active[nb] {
			if u < 0 {
				u = nb
			} else {
				w = nb
				return u, w
			}
		}
	}
	return u, w
}

func (g *VCGraph) HasEdge(u, v int32) bool {
	for i := int32(0); i < g.AdjLen[u]; i++ {
		if g.Adj[u][i] == v {
			return true
		}
	}
	return false
}

func (g *VCGraph) VerifyCover() bool {
	for i := int32(0); i < g.M; i++ {
		e := g.Edges[i]
		if !g.InCover[e.U] && !g.InCover[e.V] {
			return false
		}
	}
	return true
}
