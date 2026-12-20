package main

var gGraph Graph

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func runAndVerifySoN(params [3]int64, digest *uint64) uint64 {
	ScheduleGCM(&gGraph, &gCfgA)
	valBefore, okBefore := EvalScheduled(&gGraph, &gCfgA, params)
	if !okBefore {
		return 0xDEAD0001
	}

	nodesBefore := gGraph.LiveCount()
	stats := IdealizeAndGVN(&gGraph)
	nodesAfter := gGraph.LiveCount()
	ScheduleGCM(&gGraph, &gCfgB)
	valAfter, okAfter := EvalScheduled(&gGraph, &gCfgB, params)
	if !okAfter {
		return 0xDEAD0002
	}
	if valBefore != valAfter {
		return 0xDEAD0003
	}

	*digest = mix64(*digest, uint64(valAfter))
	*digest = mix64(*digest, uint64(nodesBefore)|(uint64(nodesAfter)<<32))
	*digest = mix64(*digest, uint64(stats.ConstantFolds)|(uint64(stats.AlgebraicIdent)<<16)|
		(uint64(stats.GvnHits)<<32)|(uint64(stats.DeadBranchesPruned)<<48))
	*digest = mix64(*digest, uint64(gCfgB.HoistedOps)|(uint64(gCfgB.SunkOps)<<32))
	return 0
}

//go:wasmexport benchmark
func benchmark() uint64 {
	var digest uint64 = 0xcbf29ce484222325

	// 1. Loop Hoist + GVN + Strength Reduction + DivMod Multi-Value Projections
	for trial := 0; trial < 4; trial++ {
		buildLoopHoistGvnCase(&gGraph)
		params := [3]int64{int64(12 + trial*3), int64(5 + trial), int64(9 - trial*2)}
		if err := runAndVerifySoN(params, &digest); err != 0 {
			return err | (1 << 8)
		}
	}

	// 2. Dead Constant Branch Pruning + Reassociation + Cold Sink
	for br := int64(1); br <= 4; br += 2 {
		for trial := 0; trial < 3; trial++ {
			buildDiamondConstFoldCase(&gGraph, br)
			params := [3]int64{int64(10 + trial*7), int64(15 - trial*4), 0}
			if err := runAndVerifySoN(params, &digest); err != 0 {
				return err | (2 << 8)
			}
		}
	}

	// 3. 12 Procedural Sea-of-Nodes graphs with nested branches + loops + GVN + GCM
	for c := 0; c < 12; c++ {
		buildProceduralSoN(&gGraph, 0xCAFEBABE0001+uint64(c)*0x9e3779b97f4a7c15)
		params := [3]int64{int64(17 + c), int64(31 - c*2), int64(5 + c*3)}
		if err := runAndVerifySoN(params, &digest); err != 0 {
			return err | (uint64(c+3) << 8)
		}
	}

	return digest
}
