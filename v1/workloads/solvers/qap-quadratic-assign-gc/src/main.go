package main

import "encoding/binary"

var (
	suiteBuf     [6]InstanceSpec
	suiteReady   bool
	startPermBuf [maxN]int
	bestOverall  [maxN]int
	hashScratch  [8]byte
)

func mixU64(h uint64, v uint64) uint64 {
	binary.LittleEndian.PutUint64(hashScratch[:], v)
	for i := 0; i < 8; i++ {
		h ^= uint64(hashScratch[i])
		h *= 1099511628211
	}
	return h
}

func shufflePerm(perm []int, n int, rng *splitMix64) {
	for i := 0; i < n; i++ {
		perm[i] = i
	}
	for i := n - 1; i > 0; i-- {
		j := rng.intn(i + 1)
		perm[i], perm[j] = perm[j], perm[i]
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !suiteReady {
		InitBenchmarkSuite(&suiteBuf)
		suiteReady = true
	}

	var h uint64 = 14695981039346656037

	for idx := 0; idx < len(suiteBuf); idx++ {
		spec := &suiteBuf[idx]
		q := &spec.Inst
		n := q.N

		// 1. Gilmore-Lawler lower bound + bounded Branch-and-Bound
		bnb := SolveBnBWithGLB(q, spec.BnBNodes)
		if !VerifyPermutation(bnb.BestPerm[:n], n) {
			panic("invalid bnb permutation")
		}
		if bnb.BestCost < bnb.RootGLB {
			panic("bnb cost below root GLB")
		}
		if EvaluateObjective(q, bnb.BestPerm[:n]) != bnb.BestCost {
			panic("bnb objective mismatch")
		}

		// 2. Multi-start Taillard O(n^2) Robust Tabu Search
		globalBestCost := bnb.BestCost
		copy(bestOverall[:n], bnb.BestPerm[:n])

		rng := newRNG(0xA5A5A5A55A5A5A5A ^ uint64(idx+1)*0x9E3779B97F4A7C15)
		var totalImprov, totalAspir, totalDiv uint64

		for ms := 0; ms < spec.MultiStarts; ms++ {
			if ms == 0 {
				copy(startPermBuf[:n], bnb.BestPerm[:n])
			} else {
				shufflePerm(startPermBuf[:n], n, &rng)
			}
			tRes := RobustTabuSearch(q, startPermBuf[:n], spec.TabuIters, rng.next())
			if !VerifyPermutation(tRes.BestPerm[:n], n) {
				panic("invalid tabu permutation")
			}
			exact := EvaluateObjective(q, tRes.BestPerm[:n])
			if exact != tRes.BestCost {
				panic("tabu delta objective mismatch")
			}
			if tRes.BestCost < bnb.RootGLB {
				panic("tabu cost below root GLB")
			}
			if tRes.BestCost < globalBestCost {
				globalBestCost = tRes.BestCost
				copy(bestOverall[:n], tRes.BestPerm[:n])
			}
			totalImprov += uint64(tRes.Improvements)
			totalAspir += uint64(tRes.Aspirations)
			totalDiv += uint64(tRes.DiversifyEvents)
		}

		// If B&B proved optimality, Ro-TS + B&B best must match B&B exact optimum
		if bnb.ProvenOpt && globalBestCost != bnb.BestCost {
			panic("optimality mismatch")
		}

		h = mixU64(h, uint64(n))
		h = mixU64(h, uint64(bnb.RootGLB))
		h = mixU64(h, uint64(globalBestCost))
		h = mixU64(h, uint64(bnb.Nodes))
		h = mixU64(h, totalImprov)
		h = mixU64(h, totalAspir)
		h = mixU64(h, totalDiv)
		for i := 0; i < n; i++ {
			h = mixU64(h, uint64(bestOverall[i]))
		}
	}

	return h
}

func main() {}
