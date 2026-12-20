package main

const (
	MaxNodes = 256
	MaxEdges = 2048
	ModPaths = 1000000007
)

type GraphEngine struct {
	n         int32
	edgeCount int32

	// Original directed graph in forward-star representation
	head       [MaxNodes]int32
	nodeWeight [MaxNodes]int32
	edgeTo     [MaxEdges]int32
	edgeWeight [MaxEdges]int32
	edgeNext   [MaxEdges]int32

	// Tarjan SCC working arrays (iterative DFS)
	disc        [MaxNodes]int32
	low         [MaxNodes]int32
	onStack     [MaxNodes]uint8
	tarjanStack [MaxNodes]int32
	tarjanTop   int32
	dfsNode     [MaxNodes]int32
	dfsEdge     [MaxNodes]int32
	dfsTop      int32
	timer       int32

	compID     [MaxNodes]int32
	compSize   [MaxNodes]int32
	compWeight [MaxNodes]int32
	numComps   int32

	// Condensation DAG in forward-star representation
	cHead      [MaxNodes]int32
	cEdgeTo    [MaxEdges]int32
	cEdgeW     [MaxEdges]int32
	cEdgeNext  [MaxEdges]int32
	cEdgeCount int32
	inDegree   [MaxNodes]int32

	// Scratch arrays for grouping nodes by SCC & deduplicating condensation edges
	compNodeHead [MaxNodes]int32
	compNodeNext [MaxNodes]int32
	seenStamp    [MaxNodes]int32
	seenEdgeIdx  [MaxNodes]int32
	stampCounter int32

	// Kahn's topological sort & longest weighted path DP
	topoQueue [MaxNodes]int32
	topoOrder [MaxNodes]int32
	topoCount int32

	dp        [MaxNodes]int64
	pathCount [MaxNodes]int64
	parent    [MaxNodes]int32
}

func (g *GraphEngine) Reset(n int32) {
	g.n = n
	g.edgeCount = 0
	g.tarjanTop = 0
	g.dfsTop = 0
	g.timer = 0
	g.numComps = 0
	g.cEdgeCount = 0
	g.stampCounter = 0
	g.topoCount = 0

	for i := int32(0); i < MaxNodes; i++ {
		g.head[i] = -1
		g.nodeWeight[i] = 0
		g.disc[i] = -1
		g.low[i] = 0
		g.onStack[i] = 0
		g.compID[i] = -1
		g.compSize[i] = 0
		g.compWeight[i] = 0
		g.cHead[i] = -1
		g.inDegree[i] = 0
		g.compNodeHead[i] = -1
		g.compNodeNext[i] = -1
		g.seenStamp[i] = 0
		g.seenEdgeIdx[i] = -1
		g.dp[i] = 0
		g.pathCount[i] = 0
		g.parent[i] = -1
	}
}

func (g *GraphEngine) AddEdge(u, v, w int32) {
	if g.edgeCount >= MaxEdges {
		return
	}
	idx := g.edgeCount
	g.edgeCount++
	g.edgeTo[idx] = v
	g.edgeWeight[idx] = w
	g.edgeNext[idx] = g.head[u]
	g.head[u] = idx
}

func nextPRNG(state *uint32) uint32 {
	x := *state
	x ^= x << 13
	x ^= x >> 17
	x ^= x << 5
	*state = x
	return x
}

// GenerateDependencyGraph builds a 256-node directed graph with realistic
// module clusters (some cyclic SCCs, some singletons), forward DAG edges,
// and occasional long feedback arcs.
func (g *GraphEngine) GenerateDependencyGraph(seed uint32, density int32) {
	g.Reset(MaxNodes)
	rng := seed
	if rng == 0 {
		rng = 0x13579BDF
	}

	// Assign deterministic positive node weights
	for i := int32(0); i < g.n; i++ {
		g.nodeWeight[i] = int32(5 + (nextPRNG(&rng) % 95))
	}

	// 16 clusters of 16 nodes each; create intra-cluster cycles & chains
	const clusterSize = 16
	for c := int32(0); c < g.n/clusterSize; c++ {
		base := c * clusterSize
		// Create 1-2 cyclic sub-blocks inside most clusters
		if (nextPRNG(&rng) & 3) != 0 {
			cycleLen := int32(3 + (nextPRNG(&rng) % 6))
			offset := int32(nextPRNG(&rng) % uint32(clusterSize-cycleLen))
			for k := int32(0); k < cycleLen; k++ {
				u := base + offset + k
				v := base + offset + ((k + 1) % cycleLen)
				w := int32(1 + (nextPRNG(&rng) % 40))
				g.AddEdge(u, v, w)
			}
		}
		// Intra-cluster forward edges
		for i := int32(0); i < clusterSize-1; i++ {
			u := base + i
			v := base + i + 1 + int32(nextPRNG(&rng)%uint32(clusterSize-i-1))
			w := int32(2 + (nextPRNG(&rng) % 50))
			g.AddEdge(u, v, w)
		}
	}

	// Cross-cluster dependency edges (predominantly forward to produce rich DAG depth,
	// plus occasional backward edges to merge clusters into larger SCCs)
	targetEdges := int32(512) + density*256
	if targetEdges > MaxEdges-64 {
		targetEdges = MaxEdges - 64
	}
	for g.edgeCount < targetEdges {
		u := int32(nextPRNG(&rng) % uint32(g.n))
		r := nextPRNG(&rng)
		var v int32
		if (r & 15) == 0 {
			// Rare backward/random edge creating cross-cluster SCCs
			v = int32(nextPRNG(&rng) % uint32(g.n))
		} else if u < g.n-1 {
			span := g.n - 1 - u
			step := int32(1 + (nextPRNG(&rng) % uint32(span)))
			v = u + step
		} else {
			v = int32(nextPRNG(&rng) % uint32(g.n))
		}
		w := int32(3 + (nextPRNG(&rng) % 120))
		g.AddEdge(u, v, w)
	}
}

// RunTarjanSCC executes iterative Tarjan's Strongly Connected Components algorithm.
func (g *GraphEngine) RunTarjanSCC() {
	for start := int32(0); start < g.n; start++ {
		if g.disc[start] != -1 {
			continue
		}

		// Push root onto explicit DFS stack
		g.disc[start] = g.timer
		g.low[start] = g.timer
		g.timer++
		g.tarjanStack[g.tarjanTop] = start
		g.tarjanTop++
		g.onStack[start] = 1

		g.dfsNode[0] = start
		g.dfsEdge[0] = g.head[start]
		g.dfsTop = 1

		for g.dfsTop > 0 {
			frame := g.dfsTop - 1
			u := g.dfsNode[frame]
			e := g.dfsEdge[frame]

			if e != -1 {
				g.dfsEdge[frame] = g.edgeNext[e]
				v := g.edgeTo[e]
				if g.disc[v] == -1 {
					g.disc[v] = g.timer
					g.low[v] = g.timer
					g.timer++
					g.tarjanStack[g.tarjanTop] = v
					g.tarjanTop++
					g.onStack[v] = 1

					g.dfsNode[g.dfsTop] = v
					g.dfsEdge[g.dfsTop] = g.head[v]
					g.dfsTop++
				} else if g.onStack[v] != 0 {
					if g.disc[v] < g.low[u] {
						g.low[u] = g.disc[v]
					}
				}
			} else {
				// Finished exploring all outgoing edges of u
				g.dfsTop--
				if g.low[u] == g.disc[u] {
					cid := g.numComps
					g.numComps++
					for {
						g.tarjanTop--
						w := g.tarjanStack[g.tarjanTop]
						g.onStack[w] = 0
						g.compID[w] = cid
						g.compSize[cid]++
						g.compWeight[cid] += g.nodeWeight[w]

						// Link w into component node list
						g.compNodeNext[w] = g.compNodeHead[cid]
						g.compNodeHead[cid] = w
						if w == u {
							break
						}
					}
				}
				if g.dfsTop > 0 {
					parent := g.dfsNode[g.dfsTop-1]
					if g.low[u] < g.low[parent] {
						g.low[parent] = g.low[u]
					}
				}
			}
		}
	}
}

// BuildCondensationDAG builds the deduplicated condensation DAG of SCCs.
// Parallel inter-component edges retain the maximum edge weight.
func (g *GraphEngine) BuildCondensationDAG() {
	for cid := int32(0); cid < g.numComps; cid++ {
		g.stampCounter++
		stamp := g.stampCounter

		for u := g.compNodeHead[cid]; u != -1; u = g.compNodeNext[u] {
			for e := g.head[u]; e != -1; e = g.edgeNext[e] {
				v := g.edgeTo[e]
				vcid := g.compID[v]
				if vcid == cid {
					continue
				}
				w := g.edgeWeight[e]
				if g.seenStamp[vcid] == stamp {
					idx := g.seenEdgeIdx[vcid]
					if w > g.cEdgeW[idx] {
						g.cEdgeW[idx] = w
					}
				} else if g.cEdgeCount < MaxEdges {
					idx := g.cEdgeCount
					g.cEdgeCount++
					g.cEdgeTo[idx] = vcid
					g.cEdgeW[idx] = w
					g.cEdgeNext[idx] = g.cHead[cid]
					g.cHead[cid] = idx
					g.inDegree[vcid]++
					g.seenStamp[vcid] = stamp
					g.seenEdgeIdx[vcid] = idx
				}
			}
		}
	}
}

// RunKahnToposort computes a deterministic topological order of the condensation DAG.
func (g *GraphEngine) RunKahnToposort() bool {
	var indeg [MaxNodes]int32
	qHead := int32(0)
	qTail := int32(0)

	for c := int32(0); c < g.numComps; c++ {
		indeg[c] = g.inDegree[c]
		if indeg[c] == 0 {
			g.topoQueue[qTail] = c
			qTail++
		}
	}

	g.topoCount = 0
	for qHead < qTail {
		u := g.topoQueue[qHead]
		qHead++
		g.topoOrder[g.topoCount] = u
		g.topoCount++

		for e := g.cHead[u]; e != -1; e = g.cEdgeNext[e] {
			v := g.cEdgeTo[e]
			indeg[v]--
			if indeg[v] == 0 {
				g.topoQueue[qTail] = v
				qTail++
			}
		}
	}

	return g.topoCount == g.numComps
}

// RunLongestPathDP computes the longest weighted path & path counts on the condensation DAG.
func (g *GraphEngine) RunLongestPathDP() (int64, int32, int64) {
	for c := int32(0); c < g.numComps; c++ {
		g.dp[c] = int64(g.compWeight[c])
		g.parent[c] = -1
		if g.inDegree[c] == 0 {
			g.pathCount[c] = 1
		} else {
			g.pathCount[c] = 0
		}
	}

	for i := int32(0); i < g.topoCount; i++ {
		u := g.topoOrder[i]
		du := g.dp[u]
		pu := g.pathCount[u]

		for e := g.cHead[u]; e != -1; e = g.cEdgeNext[e] {
			v := g.cEdgeTo[e]
			cand := du + int64(g.cEdgeW[e]) + int64(g.compWeight[v])
			if cand > g.dp[v] || (cand == g.dp[v] && (g.parent[v] == -1 || u < g.parent[v])) {
				g.dp[v] = cand
				g.parent[v] = u
			}
			g.pathCount[v] = (g.pathCount[v] + pu) % ModPaths
		}
	}

	bestWeight := int64(-1)
	bestEnd := int32(-1)
	totalPaths := int64(0)
	for c := int32(0); c < g.numComps; c++ {
		if g.dp[c] > bestWeight {
			bestWeight = g.dp[c]
			bestEnd = c
		}
		if g.cHead[c] == -1 {
			totalPaths = (totalPaths + g.pathCount[c]) % ModPaths
		}
	}
	return bestWeight, bestEnd, totalPaths
}
