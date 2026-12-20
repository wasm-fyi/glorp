package main

var gSolver = newSolver()

func fnvMix(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

func solveAndFold(h uint64, idx uint64, g Graph) (uint64, bool) {
	res := gSolver.solve(&g)
	if !res.OK {
		return 0xDEAD_0000_0000_0000 | (idx << 32) | res.ErrorCode, false
	}
	h = fnvMix(h, uint64(res.MinWeight))
	h = fnvMix(h, uint64(res.DualObjective2x))
	h = fnvMix(h, res.Digest)
	h = fnvMix(h, (uint64(res.BlossomsFormed)<<32)|uint64(res.BlossomsExpanded))
	h = fnvMix(h, (uint64(res.DualUpdates)<<32)|uint64(res.HeapPops))
	return h, true
}

func runBlossomSuite() uint64 {
	h := uint64(14695981039346656037)
	var ok bool

	if h, ok = solveAndFold(h, 1, buildEuclideanClustered(0xB105_50A1_0001)); !ok {
		return h
	}
	if h, ok = solveAndFold(h, 2, buildPetersenHypercluster(0xB105_50A1_0002)); !ok {
		return h
	}
	if h, ok = solveAndFold(h, 3, buildDenseRandomGeneral(0xB105_50A1_0003)); !ok {
		return h
	}
	if h, ok = solveAndFold(h, 4, buildToroidalOddLattice(0xB105_50A1_0004)); !ok {
		return h
	}
	if h, ok = solveAndFold(h, 5, buildNestedBlossomTorture(0xB105_50A1_0005)); !ok {
		return h
	}
	// Second round with fresh seeds to exercise deeper nested blossom expansions
	if h, ok = solveAndFold(h, 6, buildEuclideanClustered(0xB105_50A1_0006)); !ok {
		return h
	}
	if h, ok = solveAndFold(h, 7, buildNestedBlossomTorture(0xB105_50A1_0007)); !ok {
		return h
	}

	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	return runBlossomSuite()
}

func main() {}
