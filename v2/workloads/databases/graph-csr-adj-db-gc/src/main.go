package main

var (
	gRawEdges [NumEdges]RawEdge
	gGraph    CSRGraph
	gWS       QueryWorkspace
)

func fnv64(h, v uint64) uint64 {
	h ^= v
	h *= 0x100000001b3
	return h
}

func xorshift32(s *uint32) uint32 {
	x := *s
	x ^= x << 13
	x ^= x >> 17
	x ^= x << 5
	*s = x
	return x
}

func synthPropertyGraph() {
	rng := uint32(0x2468ACE1)

	for v := uint32(0); v < NumVertices; v++ {
		r := xorshift32(&rng)
		gGraph.VProps[v] = VertexProp{
			Kind:   uint8(v % 3),
			Region: uint8((r >> 2) & 7),
			Score:  100 + (r & 0x3FF),
		}
	}

	for e := 0; e < NumEdges; e++ {
		r1 := xorshift32(&rng)
		r2 := xorshift32(&rng)
		// Power-law-like hub skew on lower vertex IDs + uniform tail
		var src uint32
		if (r1 & 3) == 0 {
			src = r1 % 96
		} else {
			src = r1 % NumVertices
		}
		var dst uint32
		if (r2 & 3) == 0 {
			dst = r2 % 160
		} else {
			dst = r2 % NumVertices
		}
		if dst == src {
			dst = (dst + 1) % NumVertices
		}
		gRawEdges[e] = RawEdge{
			Src:      src,
			Dst:      dst,
			EdgeType: uint8((r1 >> 8) & 3),
			Weight:   uint16(10 + ((r2 >> 10) % 490)),
			Ts:       1700000000 + ((r1 >> 12) & 0xFFFFF),
		}
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	synthPropertyGraph()
	buildCSR(&gGraph, &gRawEdges)
	resetWorkspace(&gWS)

	h := uint64(0xcbf29ce484222325)
	h = fnv64(h, uint64(gGraph.RowOffsets[NumVertices]))

	// Verify CSR monotonicity & hash degree profile
	for v := 0; v < NumVertices; v++ {
		lo := gGraph.RowOffsets[v]
		hi := gGraph.RowOffsets[v+1]
		for e := lo + 1; e < hi; e++ {
			if gGraph.Dst[e] < gGraph.Dst[e-1] {
				return 0xDEAD0001
			}
		}
		if (v & 15) == 0 {
			h = fnv64(h, (uint64(hi-lo)<<32)|uint64(gGraph.InDegree[v]))
		}
	}

	// Query 1: Degree-filtered hub discovery
	hubCount := filterHubs(&gGraph, &gWS, 12, 0)
	h = fnv64(h, uint64(hubCount))

	limit := hubCount
	if limit > 24 {
		limit = 24
	}

	// Query 2: 2-hop edge-property filtered expansions from hubs
	for i := 0; i < limit; i++ {
		seed := gWS.Hubs[i]
		nCand := expandTwoHopFiltered(&gGraph, &gWS, seed, 0, 120, 1700100000, 1, 100, 2)
		h = fnv64(h, uint64(seed))
		h = fnv64(h, uint64(nCand))
		top := nCand
		if top > 8 {
			top = 8
		}
		for k := 0; k < top; k++ {
			c := gWS.Candidates[k]
			h = fnv64(h, (uint64(c.Vertex)<<32)|uint64(c.Score))
			h = fnv64(h, uint64(c.Paths))
		}
	}

	// Query 3: Sorted-merge common-neighbor overlap across hub pairs
	var totalCommon uint64
	for i := 0; i+1 < limit; i++ {
		u := gWS.Hubs[i]
		v := gWS.Hubs[i+1]
		cn := countCommonNeighborsSorted(&gGraph, u, v)
		totalCommon += uint64(cn)
		h = fnv64(h, uint64(cn))
	}
	h = fnv64(h, totalCommon)

	return h
}

func main() {}
