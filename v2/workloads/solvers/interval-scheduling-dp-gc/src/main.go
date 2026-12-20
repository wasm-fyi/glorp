package main

var (
	gSched SchedulerWorkspace
	gBuf   [MaxIntervals]Interval
)

func fnv64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func verifyKATs(checksum *uint64) bool {
	// 1. Classic Kleinberg-Tardos weighted interval scheduling instance
	kat := [6]Interval{
		{Start: 0, End: 4, Weight: 2, ID: 0},
		{Start: 1, End: 6, Weight: 4, ID: 1},
		{Start: 5, End: 7, Weight: 4, ID: 2},
		{Start: 2, End: 9, Weight: 7, ID: 3},
		{Start: 8, End: 10, Weight: 2, ID: 4},
		{Start: 8, End: 11, Weight: 1, ID: 5},
	}
	// Optimal: [0,4](2) + [5,7](4) + [8,10](2) = 8
	w1, ok := gSched.WeightedIntervalDP(kat[:], 6)
	if !ok || w1 != 8 {
		return false
	}

	// 2. Min-machine coloring on overlapping clique of depth 4
	m1, ok := gSched.MinMachineColoring(kat[:], 6)
	if !ok || m1 != 3 {
		return false
	}

	// 3. Exact 2-track DP: Track A [0,4](2)+[5,7](4)+[8,10](2)=8, Track B [2,9](7) -> total 15
	w2 := gSched.ExactTwoTrackDP(kat[:], 6)
	if w2 != 15 {
		return false
	}

	// 4. k=2 peeling matches 15 as well here
	kp, cnt, ok := gSched.KTrackPeelingDP(kat[:], 6, 2)
	if !ok || kp != 15 || cnt != 4 {
		return false
	}

	*checksum = fnv64(*checksum, uint64(w1))
	*checksum = fnv64(*checksum, uint64(m1))
	*checksum = fnv64(*checksum, uint64(w2))
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	h := uint64(14695981039346656037)
	if !verifyKATs(&h) {
		return 0xDEAD0001
	}

	rng := uint64(0x243f6a8885a308d3)
	for round := 0; round < 20; round++ {
		n := 48 + (round%7)*28
		if n > MaxIntervals {
			n = MaxIntervals
		}
		horizon := int32(200 + (round%5)*120)
		for i := 0; i < n; i++ {
			s := int32(splitmix64(&rng) % uint64(horizon-10))
			dur := int32(4 + (splitmix64(&rng) % 45))
			w := int64(5 + (splitmix64(&rng) % 250))
			gBuf[i] = Interval{
				Start:  s,
				End:    s + dur,
				Weight: w,
				ID:     int32(i),
			}
		}

		w1, ok1 := gSched.WeightedIntervalDP(gBuf[:n], n)
		if !ok1 {
			return 0xDEAD0002
		}
		h = fnv64(h, uint64(w1))
		h = fnv64(h, uint64(gSched.SelCount))
		for s := 0; s < gSched.SelCount; s++ {
			h = fnv64(h, uint64(gSched.Work[gSched.Selected[s]].ID))
		}

		machines, ok2 := gSched.MinMachineColoring(gBuf[:n], n)
		if !ok2 || machines == 0 {
			return 0xDEAD0003
		}
		h = fnv64(h, uint64(machines))

		k := 2 + (round % 3)
		wk, picked, ok3 := gSched.KTrackPeelingDP(gBuf[:n], n, k)
		if !ok3 || wk < w1 {
			return 0xDEAD0004
		}
		h = fnv64(h, uint64(wk))
		h = fnv64(h, uint64(picked))

		if n <= 64 {
			exact2 := gSched.ExactTwoTrackDP(gBuf[:n], n)
			if exact2 < w1 {
				return 0xDEAD0005
			}
			h = fnv64(h, uint64(exact2))
		}
	}

	return h
}

func main() {}
