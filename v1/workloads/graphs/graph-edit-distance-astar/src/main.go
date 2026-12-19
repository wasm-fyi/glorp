package main

var (
	gEngine GedEngine
	gPair   MolPair
)

//export benchmark
func benchmark() uint64 {
	cm := defaultCostModel()
	var acc uint64 = 14695981039346656037
	mix := func(v uint64) {
		acc ^= v
		acc *= 1099511628211
	}

	for inst := 0; inst < 12; inst++ {
		n := 6 + (inst % 3) // 6..8 heavy atoms (challenging exact A* search)
		ring := 5 + (inst % 2)
		seed := uint64(0x718293a4b5c6d7e8) ^ uint64(inst)*0x9e3779b97f4a7c15
		buildScaffoldMolecule(&gPair.G1, n, ring, seed)
		mutateMolecule(&gPair.G1, &gPair.G2, seed^0xa5a55a5a12345678)

		res := gEngine.SolveExactGED(cm, &gPair.G1, &gPair.G2)
		if !res.Verified {
			return 0xDEAD0001
		}
		mix(uint64(res.ExactGED))
		mix(uint64(res.InitLower))
		mix(uint64(res.InitUpper))
		mix(uint64(res.NodesPopped))
		mix(uint64(res.PrunedCount))
		mix(res.MappingHash)
	}

	return acc
}

func main() {}
