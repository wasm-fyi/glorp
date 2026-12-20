package main

type TwoHopCandidate struct {
	Vertex uint32
	Score  uint32
	Paths  uint32
}

type QueryWorkspace struct {
	Hubs        [NumVertices]uint32
	Hop1Nodes   [NumVertices]uint32
	Hop1Weight  [NumVertices]uint32
	Hop1Gen     [NumVertices]uint32
	Hop2Gen     [NumVertices]uint32
	Hop2Score   [NumVertices]uint32
	Hop2Paths   [NumVertices]uint32
	Hop2List    [NumVertices]uint32
	Candidates  [NumVertices]TwoHopCandidate
	GenCounter  uint32
}

func resetWorkspace(ws *QueryWorkspace) {
	ws.GenCounter = 0
	for i := 0; i < NumVertices; i++ {
		ws.Hop1Gen[i] = 0
		ws.Hop2Gen[i] = 0
	}
}

func filterHubs(g *CSRGraph, ws *QueryWorkspace, minOutDeg uint32, kind uint8) int {
	n := 0
	for v := uint32(0); v < NumVertices; v++ {
		deg := g.RowOffsets[v+1] - g.RowOffsets[v]
		if deg >= minOutDeg && g.VProps[v].Kind == kind {
			ws.Hubs[n] = v
			n++
		}
	}
	return n
}

func expandTwoHopFiltered(
	g *CSRGraph,
	ws *QueryWorkspace,
	seed uint32,
	type1 uint8,
	minW1 uint16,
	minTs1 uint32,
	type2 uint8,
	minW2 uint16,
	targetKind uint8,
) int {
	ws.GenCounter++
	gen := ws.GenCounter

	// Hop 1: filtered 1-hop expansion from seed
	hop1Count := 0
	sLo := g.RowOffsets[seed]
	sHi := g.RowOffsets[seed+1]
	for e := sLo; e < sHi; e++ {
		if g.EdgeType[e] != type1 || g.Weight[e] < minW1 || g.Ts[e] < minTs1 {
			continue
		}
		u := g.Dst[e]
		if u == seed {
			continue
		}
		if ws.Hop1Gen[u] != gen {
			ws.Hop1Gen[u] = gen
			ws.Hop1Weight[u] = uint32(g.Weight[e])
			ws.Hop1Nodes[hop1Count] = u
			hop1Count++
		} else if uint32(g.Weight[e]) > ws.Hop1Weight[u] {
			ws.Hop1Weight[u] = uint32(g.Weight[e])
		}
	}

	// Hop 2: expand each 1-hop neighbor and aggregate paths to 2-hop targets
	hop2Count := 0
	for i := 0; i < hop1Count; i++ {
		u := ws.Hop1Nodes[i]
		w1 := ws.Hop1Weight[u]
		uLo := g.RowOffsets[u]
		uHi := g.RowOffsets[u+1]
		for e := uLo; e < uHi; e++ {
			if g.EdgeType[e] != type2 || g.Weight[e] < minW2 {
				continue
			}
			w := g.Dst[e]
			if w == seed || ws.Hop1Gen[w] == gen {
				continue
			}
			if g.VProps[w].Kind != targetKind {
				continue
			}
			pathScore := w1 + uint32(g.Weight[e]) + (g.VProps[w].Score >> 4)
			if ws.Hop2Gen[w] != gen {
				ws.Hop2Gen[w] = gen
				ws.Hop2Score[w] = pathScore
				ws.Hop2Paths[w] = 1
				ws.Hop2List[hop2Count] = w
				hop2Count++
			} else {
				ws.Hop2Score[w] += pathScore
				ws.Hop2Paths[w]++
			}
		}
	}

	for i := 0; i < hop2Count; i++ {
		v := ws.Hop2List[i]
		ws.Candidates[i] = TwoHopCandidate{
			Vertex: v,
			Score:  ws.Hop2Score[v],
			Paths:  ws.Hop2Paths[v],
		}
	}

	// Sort candidates deterministically by (Score DESC, Paths DESC, Vertex ASC)
	for i := 1; i < hop2Count; i++ {
		c := ws.Candidates[i]
		j := i - 1
		for j >= 0 {
			cur := ws.Candidates[j]
			if cur.Score > c.Score || (cur.Score == c.Score && (cur.Paths > c.Paths || (cur.Paths == c.Paths && cur.Vertex < c.Vertex))) {
				break
			}
			ws.Candidates[j+1] = cur
			j--
		}
		ws.Candidates[j+1] = c
	}

	return hop2Count
}

func countCommonNeighborsSorted(g *CSRGraph, u, v uint32) uint32 {
	i := g.RowOffsets[u]
	iEnd := g.RowOffsets[u+1]
	j := g.RowOffsets[v]
	jEnd := g.RowOffsets[v+1]
	var common uint32
	lastMatched := uint32(0xFFFFFFFF)

	for i < iEnd && j < jEnd {
		du := g.Dst[i]
		dv := g.Dst[j]
		if du < dv {
			i++
		} else if dv < du {
			j++
		} else {
			if du != lastMatched {
				common++
				lastMatched = du
			}
			i++
			j++
		}
	}
	return common
}
