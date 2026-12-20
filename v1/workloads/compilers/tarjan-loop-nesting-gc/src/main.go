package main

var (
	gCfg    Cfg
	gHavlak HavlakEngine
)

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

	// 1. Canonical nested natural loops (3 reducible loops, max depth 2)
	gCfg.BuildNestedNatural()
	gHavlak.FindLoops(&gCfg)
	if gHavlak.ReducibleCount != 3 || gHavlak.IrreducibleCount != 0 || gHavlak.MaxNestDepth != 2 {
		return 0xDEAD0001
	}
	var ok bool
	digest, ok = gHavlak.VerifyAndHash(digest)
	if !ok {
		return 0xDEAD0002
	}

	// 2. Canonical irreducible loop nested inside outer reducible loop
	gCfg.BuildNestedIrreducible()
	gHavlak.FindLoops(&gCfg)
	if gHavlak.ReducibleCount != 1 || gHavlak.IrreducibleCount != 1 || gHavlak.MaxNestDepth != 2 {
		return 0xDEAD0003
	}
	digest, ok = gHavlak.VerifyAndHash(digest)
	if !ok {
		return 0xDEAD0004
	}

	// 3. 20 procedural CFGs (64..224 nodes) mixing reducible & irreducible loops
	for trial := int32(0); trial < 20; trial++ {
		seed := uint64(0x9e3779b97f4a7c15) + uint64(trial)*uint64(0xbf58476d1ce4e5b9)
		n := int32(64 + (trial%5)*40)
		gCfg.BuildProcedural(seed, n, (trial&1) == 1)
		gHavlak.FindLoops(&gCfg)
		digest, ok = gHavlak.VerifyAndHash(digest)
		if !ok {
			return 0xDEAD0100 + uint64(trial)
		}
	}

	return digest
}

func main() {}
