package main

import "math/bits"

const (
	MaxV      = 96
	MaxColors = 64
)

type Graph struct {
	N      int
	E      int
	AdjBit [MaxV][2]uint64
	Adj    [MaxV][MaxV]int16
	Deg    [MaxV]int16
}

func (g *Graph) Init(n int) {
	if n > MaxV {
		n = MaxV
	}
	g.N = n
	g.E = 0
	for i := 0; i < n; i++ {
		g.AdjBit[i][0] = 0
		g.AdjBit[i][1] = 0
		g.Deg[i] = 0
	}
}

func (g *Graph) HasEdge(u, v int) bool {
	if u < 0 || v < 0 || u >= g.N || v >= g.N {
		return false
	}
	return (g.AdjBit[u][v>>6] & (uint64(1) << (uint(v) & 63))) != 0
}

func (g *Graph) AddEdge(u, v int) {
	if u == v || u < 0 || v < 0 || u >= g.N || v >= g.N {
		return
	}
	if g.HasEdge(u, v) {
		return
	}
	g.AdjBit[u][v>>6] |= uint64(1) << (uint(v) & 63)
	g.AdjBit[v][u>>6] |= uint64(1) << (uint(u) & 63)
	g.Adj[u][g.Deg[u]] = int16(v)
	g.Deg[u]++
	g.Adj[v][g.Deg[v]] = int16(u)
	g.Deg[v]++
	g.E++
}

func (g *Graph) VerifyColoring(colors []int, k int) bool {
	if len(colors) < g.N {
		return false
	}
	for u := 0; u < g.N; u++ {
		cu := colors[u]
		if cu < 0 || cu >= k {
			return false
		}
		deg := int(g.Deg[u])
		for idx := 0; idx < deg; idx++ {
			v := int(g.Adj[u][idx])
			if colors[v] == cu {
				return false
			}
		}
	}
	return true
}

// CommonNeighborhoodCount counts common neighbors between u and v using bitsets.
func (g *Graph) CommonNeighborhoodCount(u, v int) int {
	c0 := bits.OnesCount64(g.AdjBit[u][0] & g.AdjBit[v][0])
	c1 := bits.OnesCount64(g.AdjBit[u][1] & g.AdjBit[v][1])
	return c0 + c1
}

// BuildPetersen builds the classic 10-vertex, 15-edge Petersen graph (chi = 3).
func BuildPetersen(g *Graph) {
	g.Init(10)
	for i := 0; i < 5; i++ {
		g.AddEdge(i, (i+1)%5)
		g.AddEdge(i, i+5)
		g.AddEdge(i+5, ((i+2)%5)+5)
	}
}

var gTmpGraph Graph

// BuildMycielski builds the Mycielski transformation M_k starting from C_5 (chi = 4 for step 1 -> 11 verts, chi = 5 for step 2 -> 23 verts).
func BuildMycielski(g *Graph, steps int) {
	g.Init(5)
	for i := 0; i < 5; i++ {
		g.AddEdge(i, (i+1)%5)
	}
	for s := 0; s < steps; s++ {
		n := g.N
		if 2*n+1 > MaxV {
			break
		}
		gTmpGraph = *g
		g.Init(2*n + 1)
		w := 2 * n
		for u := 0; u < n; u++ {
			for v := u + 1; v < n; v++ {
				if gTmpGraph.HasEdge(u, v) {
					g.AddEdge(u, v)
					g.AddEdge(u, n+v)
					g.AddEdge(n+u, v)
				}
			}
			g.AddEdge(n+u, w)
		}
	}
}

// BuildKneser72 builds Kneser graph KG(7, 2): vertices are 2-subsets of {0..6}, edges iff disjoint (21 verts, chi = 5).
func BuildKneser72(g *Graph) {
	var pairs [21][2]int
	idx := 0
	for a := 0; a < 7; a++ {
		for b := a + 1; b < 7; b++ {
			pairs[idx][0] = a
			pairs[idx][1] = b
			idx++
		}
	}
	g.Init(21)
	for i := 0; i < 21; i++ {
		for j := i + 1; j < 21; j++ {
			if pairs[i][0] != pairs[j][0] && pairs[i][0] != pairs[j][1] &&
				pairs[i][1] != pairs[j][0] && pairs[i][1] != pairs[j][1] {
				g.AddEdge(i, j)
			}
		}
	}
}

// BuildQueenGraph builds a k x k chessboard Queen graph (k <= 8 -> N <= 64).
func BuildQueenGraph(g *Graph, side int) {
	n := side * side
	g.Init(n)
	for r1 := 0; r1 < side; r1++ {
		for c1 := 0; c1 < side; c1++ {
			u := r1*side + c1
			for r2 := 0; r2 < side; r2++ {
				for c2 := 0; c2 < side; c2++ {
					v := r2*side + c2
					if v <= u {
						continue
					}
					dr := r1 - r2
					if dr < 0 {
						dr = -dr
					}
					dc := c1 - c2
					if dc < 0 {
						dc = -dc
					}
					if r1 == r2 || c1 == c2 || dr == dc {
						g.AddEdge(u, v)
					}
				}
			}
		}
	}
}

// BuildPlantedGraph builds a deterministic n-vertex graph with planted k-coloring and dense cross-class edges.
func BuildPlantedGraph(g *Graph, n, k int, densityPct uint64, seed uint64) {
	g.Init(n)
	rng := seed
	nextRand := func() uint64 {
		rng += 0x9e3779b97f4a7c15
		z := rng
		z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ^ (z >> 27)) * 0x94d049bb133111eb
		return z ^ (z >> 31)
	}
	var cls [MaxV]int
	for i := 0; i < n; i++ {
		cls[i] = i % k
	}
	// Shuffle color classes deterministically
	for i := n - 1; i > 0; i-- {
		j := int(nextRand() % uint64(i+1))
		cls[i], cls[j] = cls[j], cls[i]
	}
	// Guarantee a clique of size k on first occurrence of each color class for tight structure
	var rep [MaxColors]int
	for c := 0; c < k; c++ {
		rep[c] = -1
	}
	for i := 0; i < n; i++ {
		if rep[cls[i]] < 0 {
			rep[cls[i]] = i
		}
	}
	for a := 0; a < k; a++ {
		for b := a + 1; b < k; b++ {
			if rep[a] >= 0 && rep[b] >= 0 {
				g.AddEdge(rep[a], rep[b])
			}
		}
	}
	for u := 0; u < n; u++ {
		for v := u + 1; v < n; v++ {
			if cls[u] == cls[v] {
				continue
			}
			if (nextRand() % 100) < densityPct {
				g.AddEdge(u, v)
			}
		}
	}
}
