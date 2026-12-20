package main

import (
	"encoding/binary"
	"math/bits"
	"sort"
)

var gGraph VCGraph

func fnv64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func hashVCResult(h uint64, g *VCGraph, optK int32, stats KernelStats, calls int32, cover [MaxN]bool) uint64 {
	var buf [8]byte
	binary.LittleEndian.PutUint32(buf[0:4], uint32(optK))
	binary.LittleEndian.PutUint32(buf[4:8], uint32(calls))
	for _, b := range buf {
		h = fnv64(h, uint64(b))
	}
	h = fnv64(h, uint64(stats.PendantElims))
	h = fnv64(h, uint64(stats.TriangleElims))
	h = fnv64(h, uint64(stats.BussElims))
	h = fnv64(h, uint64(stats.NTForcedIn))
	h = fnv64(h, uint64(stats.NTForcedOut))
	h = fnv64(h, uint64(stats.CrownElims))

	var selected [MaxN]int
	cnt := 0
	var mask [4]uint64
	for i := int32(0); i < g.N; i++ {
		if cover[i] {
			selected[cnt] = int(i)
			cnt++
			mask[i>>6] |= uint64(1) << uint(i&63)
		}
	}
	sort.Ints(selected[:cnt])
	popSum := 0
	for i := 0; i < 4; i++ {
		popSum += bits.OnesCount64(mask[i])
		h = fnv64(h, mask[i])
	}
	h = fnv64(h, uint64(popSum))
	for i := 0; i < cnt; i++ {
		h = fnv64(h, uint64(selected[i]))
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	h := uint64(14695981039346656037)

	// 1. KAT: Crown + Pendant + Triangle graph (exact OPT = 18)
	expectedK := BuildCrownKATGraph(&gGraph)
	k1, st1, c1, cov1 := SolveExactMinVertexCover(&gGraph)
	if k1 != expectedK || !gGraph.VerifyCover() {
		return 0xDEAD0001
	}
	h = hashVCResult(h, &gGraph, k1, st1, c1, cov1)

	// 2. Scale-free Barabasi-Albert graph (N = 104)
	BuildScaleFreeGraph(&gGraph, 104, 0x123456789ABCDEF0)
	k2, st2, c2, cov2 := SolveExactMinVertexCover(&gGraph)
	if k2 <= 0 || !gGraph.VerifyCover() {
		return 0xDEAD0002
	}
	h = hashVCResult(h, &gGraph, k2, st2, c2, cov2)

	// 3. Sparse random graph (N = 84, M = 190)
	BuildSparseRandomGraph(&gGraph, 84, 190, 0xCAFEBABEDEADBEEF)
	k3, st3, c3, cov3 := SolveExactMinVertexCover(&gGraph)
	if k3 <= 0 || !gGraph.VerifyCover() {
		return 0xDEAD0003
	}
	h = hashVCResult(h, &gGraph, k3, st3, c3, cov3)

	// 4. 8x10 grid with diagonal chords + pendants (N = 96)
	BuildGridWithChords(&gGraph, 0x9988776655443322)
	k4, st4, c4, cov4 := SolveExactMinVertexCover(&gGraph)
	if k4 <= 0 || !gGraph.VerifyCover() {
		return 0xDEAD0004
	}
	h = hashVCResult(h, &gGraph, k4, st4, c4, cov4)

	return h
}

func main() {}
