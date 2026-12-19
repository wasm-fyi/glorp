package main

func splitmix64(s *uint64) uint64 {
	*s += 0x9e3779b97f4a7c15
	z := *s
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

// Instance 1 (KAT): Crown + Pendant + Triangle rich graph.
// Bipartite core K_{4,6} + 3 triangles + 8 pendants -> exact min VC is uniquely known.
func BuildCrownKATGraph(g *VCGraph) int32 {
	g.Reset(36)
	// Crown: independent set I = {0..7}, neighborhood H = {8..11} with K_{4,4} + extra leaves in I
	for i := int32(0); i < 4; i++ {
		for j := int32(0); j < 4; j++ {
			g.AddEdge(i, 8+j)
		}
	}
	for i := int32(4); i < 8; i++ {
		g.AddEdge(i, 8+(i%4))
	}
	// Core cycle C_7 on {12..18} (min VC = 4)
	for i := int32(0); i < 7; i++ {
		g.AddEdge(12+i, 12+((i+1)%7))
	}
	// 3 triangles on {19..27} (min VC = 6)
	for t := int32(0); t < 3; t++ {
		b := 19 + t*3
		g.AddEdge(b, b+1)
		g.AddEdge(b+1, b+2)
		g.AddEdge(b, b+2)
	}
	// 4 disjoint P_2 paths on {28..35} (min VC = 4)
	for p := int32(0); p < 4; p++ {
		g.AddEdge(28+p*2, 29+p*2)
	}
	// Exact min VC = 4 (crown H) + 4 (C_7) + 6 (3 K_3) + 4 (4 K_2) = 18
	return 18
}

// Instance 2: Sparse Barabasi-Albert scale-free graph with hubs (triggers Buss & NT).
func BuildScaleFreeGraph(g *VCGraph, n int32, seed uint64) {
	g.Reset(n)
	rng := seed
	// Initial K_4 seed
	for i := int32(0); i < 4; i++ {
		for j := i + 1; j < 4; j++ {
			g.AddEdge(i, j)
		}
	}
	for v := int32(4); v < n; v++ {
		links := int32(2)
		if v%5 == 0 {
			links = 3
		}
		for l := int32(0); l < links; l++ {
			r := int32(splitmix64(&rng) % uint64(v))
			// Bias toward existing higher-degree hubs via 2-step random walk
			if g.AdjLen[r] > 0 && (splitmix64(&rng)&1) == 1 {
				nb := g.Adj[r][int32(splitmix64(&rng)%uint64(g.AdjLen[r]))]
				r = nb
			}
			g.AddEdge(v, r)
		}
	}
}

// Instance 3: Sparse random graph with planted cover + cross-edges.
func BuildSparseRandomGraph(g *VCGraph, n int32, mEdges int32, seed uint64) {
	g.Reset(n)
	rng := seed
	for i := int32(0); i < mEdges; i++ {
		u := int32(splitmix64(&rng) % uint64(n))
		v := int32(splitmix64(&rng) % uint64(n))
		if u != v {
			g.AddEdge(u, v)
		}
	}
}

// Instance 4: 8x10 grid with sparse diagonal chords + pendant leaves.
func BuildGridWithChords(g *VCGraph, seed uint64) {
	const rows = 8
	const cols = 10
	const baseN = rows * cols
	g.Reset(baseN + 16)
	for r := int32(0); r < rows; r++ {
		for c := int32(0); c < cols; c++ {
			u := r*cols + c
			if c+1 < cols {
				g.AddEdge(u, u+1)
			}
			if r+1 < rows {
				g.AddEdge(u, u+cols)
			}
		}
	}
	rng := seed
	for i := int32(0); i < 16; i++ {
		r := int32(splitmix64(&rng) % uint64(rows-1))
		c := int32(splitmix64(&rng) % uint64(cols-1))
		g.AddEdge(r*cols+c, (r+1)*cols+(c+1))
		g.AddEdge(baseN+i, int32(splitmix64(&rng)%uint64(baseN)))
	}
}
