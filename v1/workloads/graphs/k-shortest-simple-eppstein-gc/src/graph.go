package main

const (
	MaxNodes = 256
	MaxEdges = 2560
	InfDist  = int64(1 << 60)
)

type Edge struct {
	U int32
	V int32
	W int64
}

type Graph struct {
	N      int32
	M      int32
	Edges  [MaxEdges]Edge
	FwdRow [MaxNodes + 1]int32
	FwdIdx [MaxEdges]int32
	RevRow [MaxNodes + 1]int32
	RevIdx [MaxEdges]int32
}

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func (g *Graph) Reset(n int32) {
	g.N = n
	g.M = 0
}

func (g *Graph) AddEdge(u, v int32, w int64) {
	if g.M >= MaxEdges {
		return
	}
	g.Edges[g.M] = Edge{U: u, V: v, W: w}
	g.M++
}

func (g *Graph) Finalize() {
	n := g.N
	for i := int32(0); i <= n; i++ {
		g.FwdRow[i] = 0
		g.RevRow[i] = 0
	}
	for i := int32(0); i < g.M; i++ {
		g.FwdRow[g.Edges[i].U+1]++
		g.RevRow[g.Edges[i].V+1]++
	}
	for i := int32(0); i < n; i++ {
		g.FwdRow[i+1] += g.FwdRow[i]
		g.RevRow[i+1] += g.RevRow[i]
	}
	var fPos, rPos [MaxNodes]int32
	for i := int32(0); i < n; i++ {
		fPos[i] = g.FwdRow[i]
		rPos[i] = g.RevRow[i]
	}
	for i := int32(0); i < g.M; i++ {
		u := g.Edges[i].U
		v := g.Edges[i].V
		g.FwdIdx[fPos[u]] = i
		fPos[u]++
		g.RevIdx[rPos[v]] = i
		rPos[v]++
	}
}

func BuildSmallCyclicTest(g *Graph) {
	g.Reset(8)
	g.AddEdge(0, 1, 3)
	g.AddEdge(0, 2, 5)
	g.AddEdge(1, 2, 1)
	g.AddEdge(1, 3, 4)
	g.AddEdge(2, 1, 2) // cycle 1<->2
	g.AddEdge(2, 4, 3)
	g.AddEdge(3, 5, 2)
	g.AddEdge(3, 2, 1)
	g.AddEdge(4, 3, 2)
	g.AddEdge(4, 6, 4)
	g.AddEdge(5, 4, 1) // cycle 3->5->4->3
	g.AddEdge(5, 7, 6)
	g.AddEdge(6, 7, 2)
	g.AddEdge(6, 5, 1)
	g.Finalize()
}

func BuildTransitNetwork(g *Graph, n int32, seed uint64) {
	if n > MaxNodes {
		n = MaxNodes
	}
	g.Reset(n)
	rng := seed

	for u := int32(0); u < n-1; u++ {
		// Forward spine ensuring s=0 can reach t=n-1
		wSpine := int64(5 + (splitmix64(&rng) % 15))
		g.AddEdge(u, u+1, wSpine)

		// Forward skip links across 2..10 hops
		deg := int32(3 + (splitmix64(&rng) % 4))
		for k := int32(0); k < deg; k++ {
			jump := int32(2 + (splitmix64(&rng) % 11))
			v := u + jump
			if v < n {
				w := int64(4 + (splitmix64(&rng) % 28))
				g.AddEdge(u, v, w)
			}
		}

		// Controlled backward links to create positive-weight cycles for K-shortest walks
		if u > 4 && (u%3 == 0) {
			back := int32(1 + (splitmix64(&rng) % 5))
			v := u - back
			w := int64(6 + (splitmix64(&rng) % 20))
			g.AddEdge(u, v, w)
		}
	}
	g.Finalize()
}

func BuildGridShortcutGraph(g *Graph, rows, cols int32, seed uint64) {
	n := rows * cols
	if n > MaxNodes {
		return
	}
	g.Reset(n)
	rng := seed

	for r := int32(0); r < rows; r++ {
		for c := int32(0); c < cols; c++ {
			u := r*cols + c
			if c+1 < cols {
				g.AddEdge(u, u+1, int64(3+(splitmix64(&rng)%12)))
			}
			if r+1 < rows {
				g.AddEdge(u, u+cols, int64(3+(splitmix64(&rng)%12)))
			}
			if c > 0 && (r+c)%2 == 0 {
				g.AddEdge(u, u-1, int64(7+(splitmix64(&rng)%14)))
			}
			if r > 0 && (r*3+c)%5 == 0 {
				g.AddEdge(u, u-cols, int64(9+(splitmix64(&rng)%16)))
			}
			if r+1 < rows && c+1 < cols && ((r^c)&1) == 1 {
				g.AddEdge(u, u+cols+1, int64(5+(splitmix64(&rng)%18)))
			}
		}
	}
	g.Finalize()
}
