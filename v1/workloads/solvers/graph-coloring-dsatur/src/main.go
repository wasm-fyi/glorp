package main

var (
	gGraph Graph
	gDS    DSATURWorkspace
)

func fnv64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func verifyKATs(checksum *uint64) bool {
	// 1. Petersen graph: exact chromatic number chi = 3
	BuildPetersen(&gGraph)
	kPet := gDS.SolveChromaticNumber(&gGraph, 400, 40000, 0x1111)
	if kPet != 3 || !gGraph.VerifyColoring(gDS.BestColor[:gGraph.N], kPet) {
		return false
	}
	*checksum = fnv64(*checksum, uint64(kPet))

	// 2. Mycielski M4 (11 vertices, triangle-free, chi = 4)
	BuildMycielski(&gGraph, 1)
	kM4 := gDS.SolveChromaticNumber(&gGraph, 600, 60000, 0x2222)
	if kM4 != 4 || !gGraph.VerifyColoring(gDS.BestColor[:gGraph.N], kM4) {
		return false
	}
	*checksum = fnv64(*checksum, uint64(kM4))

	// 3. Kneser KG(7, 2) (21 vertices, chi = 7 - 2*2 + 2 = 5)
	BuildKneser72(&gGraph)
	kKn := gDS.SolveChromaticNumber(&gGraph, 1200, 80000, 0x3333)
	if kKn != 5 || !gGraph.VerifyColoring(gDS.BestColor[:gGraph.N], kKn) {
		return false
	}
	*checksum = fnv64(*checksum, uint64(kKn))

	return true
}

//go:export benchmark
func benchmark() uint64 {
	h := uint64(14695981039346656037)
	if !verifyKATs(&h) {
		return 0xDEAD0001
	}

	// Suite 1: Mycielski M5 (23 vertices, triangle-free, chi = 5)
	BuildMycielski(&gGraph, 2)
	kM5 := gDS.SolveChromaticNumber(&gGraph, 1500, 50000, 0x4444)
	if !gGraph.VerifyColoring(gDS.BestColor[:gGraph.N], kM5) {
		return 0xDEAD0002
	}
	h = fnv64(h, uint64(kM5))
	h = fnv64(h, gDS.NodesVisited)

	// Suite 2: Queen graphs Q5, Q6, Q7 (25, 36, 49 vertices)
	for side := 5; side <= 7; side++ {
		BuildQueenGraph(&gGraph, side)
		kQ := gDS.SolveChromaticNumber(&gGraph, 1600, 35000, uint64(0x5555+side))
		if !gGraph.VerifyColoring(gDS.BestColor[:gGraph.N], kQ) {
			return 0xDEAD0003
		}
		h = fnv64(h, uint64(kQ))
		h = fnv64(h, uint64(gGraph.CommonNeighborhoodCount(0, side+1)))
		for v := 0; v < gGraph.N; v++ {
			h = fnv64(h, uint64(gDS.BestColor[v]))
		}
	}

	// Suite 3: Planted k-colorable dense graphs (32..80 vertices, k=4..8)
	configs := [6]struct {
		n, k    int
		density uint64
		seed    uint64
	}{
		{32, 4, 48, 0x9e3779b97f4a7c15},
		{40, 5, 52, 0x517cc1b727220a95},
		{48, 6, 45, 0xbf58476d1ce4e5b9},
		{56, 6, 55, 0x94d049bb133111eb},
		{64, 7, 42, 0x2545f4914f6cdd1d},
		{80, 8, 38, 0x85ebca6b7a2c1234},
	}

	for _, cfg := range configs {
		BuildPlantedGraph(&gGraph, cfg.n, cfg.k, cfg.density, cfg.seed)
		kFound := gDS.SolveChromaticNumber(&gGraph, 1400, 25000, cfg.seed^0xA5A5A5A5)
		if kFound > cfg.k || !gGraph.VerifyColoring(gDS.BestColor[:gGraph.N], kFound) {
			return 0xDEAD0004
		}
		h = fnv64(h, uint64(kFound))
		h = fnv64(h, uint64(gDS.LowerBound))
		h = fnv64(h, gDS.NodesVisited)
		for v := 0; v < gGraph.N; v++ {
			h = fnv64(h, uint64(gDS.BestColor[v]))
		}
	}

	return h
}

func main() {}
