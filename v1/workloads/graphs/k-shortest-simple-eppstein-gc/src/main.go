package main

var (
	gGraph Graph
	gWs    EppsteinWorkspace
	gOutA  [256]int64
	gOutB  [256]int64
)

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	digest := uint64(0xcbf29ce484222325)

	// 1. Exact cross-check on 8-node cyclic graph (K = 32) vs brute-force walk expansion
	BuildSmallCyclicTest(&gGraph)
	nEpp := FindKShortestWalks(&gGraph, 0, 7, 32, gOutA[:], &gWs)
	nBrute := BruteForceKShortestWalks(&gGraph, 0, 7, 32, gOutB[:], &gWs)
	if nEpp != 32 || nBrute != 32 {
		return 0xDEAD000100000000 | uint64(nEpp)
	}
	for i := 0; i < 32; i++ {
		if gOutA[i] != gOutB[i] {
			return 0xDEAD000200000000 | uint64(i)
		}
		digest = mix64(digest, uint64(gOutA[i]))
	}

	// 2. 160-node directed transit network with feedback cycles (K = 128)
	BuildTransitNetwork(&gGraph, 160, 0x1F2E3D4C5A6B7C8D)
	c1 := FindKShortestWalks(&gGraph, 0, 159, 128, gOutA[:], &gWs)
	if c1 != 128 {
		return 0xDEAD000300000000 | uint64(c1)
	}
	for i := 1; i < c1; i++ {
		if gOutA[i] < gOutA[i-1] {
			return 0xDEAD000400000000 | uint64(i)
		}
	}
	digest = mix64(digest, uint64(gWs.DCount))
	for i := 0; i < c1; i++ {
		digest = mix64(digest, uint64(gOutA[i]))
	}

	// 3. 14x16 = 224-node cyclic grid-shortcut network (K = 256)
	BuildGridShortcutGraph(&gGraph, 14, 16, 0x9E3779B97F4A7C15)
	c2 := FindKShortestWalks(&gGraph, 0, 223, 256, gOutA[:], &gWs)
	if c2 != 256 {
		return 0xDEAD000500000000 | uint64(c2)
	}
	for i := 1; i < c2; i++ {
		if gOutA[i] < gOutA[i-1] {
			return 0xDEAD000600000000 | uint64(i)
		}
	}
	digest = mix64(digest, uint64(gWs.DCount))
	for i := 0; i < c2; i++ {
		digest = mix64(digest, uint64(gOutA[i]))
	}

	return digest
}

func main() {}
