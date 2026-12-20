package main

var engine GraphEngine

func mix64(h uint64, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	var digest uint64 = 0xcbf29ce484222325

	seeds := [4]uint32{
		0x1F2E3D4C,
		0xA5A5F00D,
		0x9E3779B9,
		0xCAFEBABE,
	}

	for trial := int32(0); trial < 4; trial++ {
		engine.GenerateDependencyGraph(seeds[trial], trial+1)
		engine.RunTarjanSCC()

		// Verify Tarjan SCC partition invariant
		var totalAssigned int32
		for c := int32(0); c < engine.numComps; c++ {
			totalAssigned += engine.compSize[c]
		}
		if totalAssigned != engine.n {
			return 0xDEAD000100000000 | uint64(totalAssigned)
		}

		engine.BuildCondensationDAG()
		if !engine.RunKahnToposort() {
			return 0xDEAD000200000000 | uint64(engine.topoCount)
		}

		bestWeight, bestEnd, totalPaths := engine.RunLongestPathDP()

		digest = mix64(digest, uint64(engine.numComps))
		digest = mix64(digest, uint64(engine.cEdgeCount))
		digest = mix64(digest, uint64(bestWeight))
		digest = mix64(digest, uint64(totalPaths))

		// Fold SCC assignments and topological order
		for i := int32(0); i < engine.n; i++ {
			digest = mix64(digest, uint64(engine.compID[i])<<16|uint64(engine.disc[i]))
		}
		for i := int32(0); i < engine.topoCount; i++ {
			c := engine.topoOrder[i]
			digest = mix64(digest, uint64(c)<<32|uint64(engine.dp[c]))
		}

		// Trace critical path back to source
		cur := bestEnd
		steps := int32(0)
		for cur != -1 && steps < MaxNodes {
			digest = mix64(digest, uint64(cur)<<8|uint64(engine.compSize[cur]))
			cur = engine.parent[cur]
			steps++
		}
	}

	return digest
}

func main() {}
