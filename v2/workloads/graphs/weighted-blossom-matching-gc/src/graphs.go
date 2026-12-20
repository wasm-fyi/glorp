package main

import "math"

// Pre-allocated edge buffer reused across benchmark graph builders
var gEdgesBuf = make([]Edge, 0, MaxEdges)
var gHasEdge [MaxVertices * MaxVertices]uint16
var gEdgeEpoch uint16

func resetGraph(n int) Graph {
	gEdgesBuf = gEdgesBuf[:0]
	gEdgeEpoch++
	if gEdgeEpoch == 0 {
		for i := range gHasEdge {
			gHasEdge[i] = 0
		}
		gEdgeEpoch = 1
	}
	return Graph{N: n, Edges: gEdgesBuf}
}

func addUndirectedEdge(g *Graph, u, v int, w int64) {
	if u == v || u < 0 || v < 0 || u >= g.N || v >= g.N {
		return
	}
	if u > v {
		u, v = v, u
	}
	idx := u*MaxVertices + v
	if gHasEdge[idx] == gEdgeEpoch {
		return
	}
	if len(g.Edges) >= MaxEdges {
		return
	}
	gHasEdge[idx] = gEdgeEpoch
	g.Edges = append(g.Edges, Edge{U: int32(u), V: int32(v), W: w})
}

// 1) 2D Clustered Euclidean Metric Graph (Christofides TSP matching subproblem, N=140)
func buildEuclideanClustered(seed uint64) Graph {
	const N = 140
	g := resetGraph(N)
	rng := newRng(seed)

	var px [N]float64
	var py [N]float64
	const clusters = 7
	var cx [clusters]float64
	var cy [clusters]float64
	for c := 0; c < clusters; c++ {
		ang := float64(c) * (2.0 * math.Pi / float64(clusters))
		cx[c] = 500.0 + 340.0*math.Cos(ang)
		cy[c] = 500.0 + 340.0*math.Sin(ang)
	}
	for i := 0; i < N; i++ {
		c := i % clusters
		px[i] = cx[c] + float64(rng.nextRange(-120, 120))
		py[i] = cy[c] + float64(rng.nextRange(-120, 120))
	}

	// Dense intra-cluster + inter-cluster edges with Euclidean integer costs
	for i := 0; i < N; i++ {
		for j := i + 1; j < N; j++ {
			sameCluster := (i % clusters) == (j % clusters)
			if sameCluster || ((i*13+j*7)%5 == 0) || (j == i+1) {
				dx := px[i] - px[j]
				dy := py[i] - py[j]
				d := int64(math.Sqrt(dx*dx+dy*dy)*10.0 + 0.5)
				addUndirectedEdge(&g, i, j, d)
			}
		}
	}
	return g
}

// 2) Interconnected Petersen Odd-Cycle Stress Graph (12 Petersen blocks = 120 vertices)
// Petersen graphs are bridgeless cubic non-bipartite graphs rich in 5-cycles, forcing
// repeated blossom contractions and T-blossom dual-zero expansions.
func buildPetersenHypercluster(seed uint64) Graph {
	const blocks = 12
	const N = blocks * 10 // 120 vertices
	g := resetGraph(N)
	rng := newRng(seed)

	for b := 0; b < blocks; b++ {
		off := b * 10
		// Outer 5-cycle: 0-1-2-3-4-0
		for i := 0; i < 5; i++ {
			addUndirectedEdge(&g, off+i, off+((i+1)%5), int64(rng.nextRange(15, 65)))
			// Spokes i -- i+5
			addUndirectedEdge(&g, off+i, off+5+i, int64(rng.nextRange(25, 85)))
			// Inner 5-star: 5+i -- 5+((i+2)%5)
			addUndirectedEdge(&g, off+5+i, off+5+((i+2)%5), int64(rng.nextRange(12, 60)))
		}
		// Extra chordal shortcuts creating overlapping odd cycles
		addUndirectedEdge(&g, off+0, off+2, int64(rng.nextRange(30, 95)))
		addUndirectedEdge(&g, off+1, off+8, int64(rng.nextRange(30, 95)))
		addUndirectedEdge(&g, off+3, off+6, int64(rng.nextRange(30, 95)))
	}

	// Cross-block odd-cycle bridges forming a macro-ring + chords
	for b := 0; b < blocks; b++ {
		nb := (b + 1) % blocks
		nb2 := (b + 5) % blocks
		for k := 0; k < 4; k++ {
			u := b*10 + rng.nextRange(0, 9)
			v := nb*10 + rng.nextRange(0, 9)
			addUndirectedEdge(&g, u, v, int64(rng.nextRange(40, 140)))
		}
		for k := 0; k < 3; k++ {
			u := b*10 + rng.nextRange(0, 9)
			v := nb2*10 + rng.nextRange(0, 9)
			addUndirectedEdge(&g, u, v, int64(rng.nextRange(55, 165)))
		}
	}
	return g
}

// 3) Dense General Weighted Graph with Negative Rebates & Multimodal Costs (N=160)
func buildDenseRandomGeneral(seed uint64) Graph {
	const N = 160
	g := resetGraph(N)
	rng := newRng(seed)

	// Guaranteed Hamiltonian cycle backbone (ensures perfect matching exists)
	for i := 0; i < N; i++ {
		addUndirectedEdge(&g, i, (i+1)%N, int64(rng.nextRange(80, 220)))
	}

	// ~2400 random edges with bimodal/negative weight distribution
	for e := 0; e < 2600; e++ {
		u := rng.nextRange(0, N-1)
		v := rng.nextRange(0, N-1)
		if u == v {
			continue
		}
		var w int64
		mode := e & 7
		if mode == 0 {
			w = int64(rng.nextRange(-40, 25))
		} else if mode < 4 {
			w = int64(rng.nextRange(20, 140))
		} else {
			w = int64(rng.nextRange(120, 420))
		}
		addUndirectedEdge(&g, u, v, w)
	}
	return g
}

// 4) 3D Toroidal Lattice + Odd-Chord Matching Graph (4x4x8 = 128 vertices)
func buildToroidalOddLattice(seed uint64) Graph {
	const X, Y, Z = 4, 4, 8
	const N = X * Y * Z // 128
	g := resetGraph(N)
	rng := newRng(seed)

	id := func(x, y, z int) int {
		return ((z%Z)*Y+(y%Y))*X + (x % X)
	}

	for z := 0; z < Z; z++ {
		for y := 0; y < Y; y++ {
			for x := 0; x < X; x++ {
				u := id(x, y, z)
				// Orthogonal lattice edges
				addUndirectedEdge(&g, u, id(x+1, y, z), int64(rng.nextRange(10, 90)))
				addUndirectedEdge(&g, u, id(x, y+1, z), int64(rng.nextRange(10, 90)))
				addUndirectedEdge(&g, u, id(x, y, z+1), int64(rng.nextRange(12, 95)))
				// Face & body diagonals (introduce triangles and 5-cycles, breaking bipartiteness!)
				addUndirectedEdge(&g, u, id(x+1, y+1, z), int64(rng.nextRange(14, 98)))
				addUndirectedEdge(&g, u, id(x+1, y, z+1), int64(rng.nextRange(16, 102)))
				if ((x + y + z) & 1) == 0 {
					addUndirectedEdge(&g, u, id(x+1, y+1, z+1), int64(rng.nextRange(20, 110)))
				}
			}
		}
	}
	return g
}

// 5) Nested Odd-Ring Blossom Hierarchy Torture Graph (N=132)
// Constructs tightly weighted 3-cycles and 5-cycles linked into 7-rings and 11-rings
// to force multi-level nested blossom shrinking and subsequent T-blossom expansions.
func buildNestedBlossomTorture(seed uint64) Graph {
	const rings = 22
	const ringSize = 5 // 22 * 5 = 110 ring vertices + 22 hub connectors = 132 vertices
	const N = 132
	g := resetGraph(N)
	rng := newRng(seed)

	for r := 0; r < rings; r++ {
		off := r * ringSize
		// Tight low-weight 5-cycle (encourages immediate 5-blossom contraction)
		for i := 0; i < ringSize; i++ {
			addUndirectedEdge(&g, off+i, off+((i+1)%ringSize), int64(rng.nextRange(5, 18)))
		}
		// Internal triangle chord
		addUndirectedEdge(&g, off+0, off+2, int64(rng.nextRange(7, 22)))
		addUndirectedEdge(&g, off+1, off+4, int64(rng.nextRange(8, 24)))

		// Connect ring to its dedicated hub vertex (110 + r)
		hub := 110 + r
		addUndirectedEdge(&g, off+0, hub, int64(rng.nextRange(20, 50)))
		addUndirectedEdge(&g, off+3, hub, int64(rng.nextRange(20, 50)))
	}

	// Connect rings into super-odd-cycles (length 3, 5, 7) with medium weights
	for r := 0; r < rings; r++ {
		rNext := (r + 1) % rings
		rSkip := (r + 3) % rings
		rFar := (r + 7) % rings
		addUndirectedEdge(&g, r*ringSize+2, rNext*ringSize+4, int64(rng.nextRange(18, 45)))
		addUndirectedEdge(&g, r*ringSize+1, rSkip*ringSize+3, int64(rng.nextRange(22, 55)))
		addUndirectedEdge(&g, 110+r, 110+rNext, int64(rng.nextRange(25, 65)))
		addUndirectedEdge(&g, 110+r, 110+rSkip, int64(rng.nextRange(30, 80)))
		addUndirectedEdge(&g, r*ringSize+4, 110+rFar, int64(rng.nextRange(28, 75)))
	}
	return g
}
