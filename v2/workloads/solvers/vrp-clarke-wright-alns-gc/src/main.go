package main

import (
	"encoding/binary"
	"math"
)

var gWS VRPWorkspace

func fnv64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func quantCost(v float64) uint64 {
	q := math.Round(v * 1000.0)
	return uint64(int64(q))
}

func hashVRPResult(h uint64, ws *VRPWorkspace) uint64 {
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], quantCost(ws.Stats.BestCost))
	for _, b := range buf {
		h = fnv64(h, uint64(b))
	}

	h = fnv64(h, quantCost(ws.Stats.InitCost))
	h = fnv64(h, uint64(ws.Best.NumRoutes))
	h = fnv64(h, uint64(ws.Stats.GlobalBestHits))
	h = fnv64(h, uint64(ws.Stats.AcceptedBetter))
	h = fnv64(h, uint64(ws.Stats.AcceptedWorse))
	h = fnv64(h, uint64(ws.Stats.LocalSearchMoves))

	for i := 0; i < NumDestroyOp; i++ {
		h = fnv64(h, uint64(ws.Stats.DestroyUsage[i]))
	}
	for i := 0; i < NumRepairOp; i++ {
		h = fnv64(h, uint64(ws.Stats.RepairUsage[i]))
	}

	for r := int32(0); r < ws.Best.NumRoutes; r++ {
		rt := &ws.Best.Routes[r]
		h = fnv64(h, uint64(rt.Len))
		h = fnv64(h, uint64(rt.Load))
		h = fnv64(h, quantCost(rt.Cost))
		for p := int32(0); p < rt.Len; p++ {
			h = fnv64(h, uint64(rt.Nodes[p]))
		}
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	h := uint64(14695981039346656037)

	// Instance 0: Small 14-customer 3-cluster self-check
	BuildInstanceSmallCheck(&gWS.Inst)
	if !SolveCVRP(&gWS, 120, 0x1111222233334444) {
		return 0xDEAD0001
	}
	h = hashVRPResult(h, &gWS)

	// Instance 1: Clustered Urban Delivery (48 customers, Q=100)
	BuildInstanceClustered48(&gWS.Inst)
	if !SolveCVRP(&gWS, 220, 0x2222333344445555) {
		return 0xDEAD0002
	}
	h = hashVRPResult(h, &gWS)

	// Instance 2: Uniform Suburban Distribution (60 customers, Q=120)
	BuildInstanceRandom60(&gWS.Inst)
	if !SolveCVRP(&gWS, 200, 0x3333444455556666) {
		return 0xDEAD0003
	}
	h = hashVRPResult(h, &gWS)

	// Instance 3: Mixed Regional Hub-Spoke Fleet (72 customers, Q=140)
	BuildInstanceMixedRC72(&gWS.Inst)
	if !SolveCVRP(&gWS, 180, 0x4444555566667777) {
		return 0xDEAD0004
	}
	h = hashVRPResult(h, &gWS)

	return h
}

func main() {}
