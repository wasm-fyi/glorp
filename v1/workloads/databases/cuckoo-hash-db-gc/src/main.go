package main

import "encoding/binary"

var (
	gCuckoo CuckooTable
	gKeys   [2048]uint64
	gVals   [2048]uint64
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fnv1a64(h, v uint64) uint64 {
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], v)
	for _, b := range buf {
		h ^= uint64(b)
		h *= 1099511628211
	}
	return h
}

func verifyCuckooKat() uint64 {
	gCuckoo.Reset()
	rng := uint64(0x243f6a8885a308d3)

	// Drive to 96.1% load factor (1968 / 2048 slots)
	const targetKeys = 1968
	for i := 0; i < targetKeys; i++ {
		k := (splitmix64(&rng) << 12) | uint64(i)
		v := k ^ 0xA5A5A5A55A5A5A5A
		gKeys[i] = k
		gVals[i] = v
		if !gCuckoo.Insert(k, v) {
			return 0xDEAD7001
		}
	}

	if gCuckoo.Count != targetKeys || gCuckoo.Evictions == 0 {
		return 0xDEAD7002
	}

	// Verify 100% of inserted keys
	for i := 0; i < targetKeys; i++ {
		v, ok := gCuckoo.Lookup(gKeys[i])
		if !ok || v != gVals[i] {
			return 0xDEAD7003
		}
	}

	// Delete 168 keys and re-insert 168 new keys to exercise stash promotion & re-eviction
	for i := 0; i < 168; i++ {
		if !gCuckoo.Delete(gKeys[i*11]) {
			return 0xDEAD7004
		}
	}
	for i := 0; i < 168; i++ {
		nk := (splitmix64(&rng) << 12) | uint64(3000+i)
		nv := nk * 17
		gKeys[i*11] = nk
		gVals[i*11] = nv
		if !gCuckoo.Insert(nk, nv) {
			return 0xDEAD7005
		}
	}

	for i := 0; i < targetKeys; i++ {
		v, ok := gCuckoo.Lookup(gKeys[i])
		if !ok || v != gVals[i] {
			return 0xDEAD7006
		}
	}

	return 0
}

func runCuckooWorkload() uint64 {
	var h uint64 = 14695981039346656037
	rng := uint64(0x9e3779b97f4a7c15)

	for round := 0; round < 3; round++ {
		gCuckoo.Reset()
		nKeys := 1950 + round*12 // 95.2% to 96.4% load factor
		for i := 0; i < nKeys; i++ {
			k := (splitmix64(&rng) << 12) | uint64(i)
			v := splitmix64(&rng)
			gKeys[i] = k
			gVals[i] = v
			if gCuckoo.Insert(k, v) {
				h = fnv1a64(h, v)
			}
		}

		// Update pass on every 5th key
		for i := 0; i < nKeys; i += 5 {
			nv := gVals[i] ^ 0x135724689abcdef0
			gVals[i] = nv
			_ = gCuckoo.Insert(gKeys[i], nv)
		}

		// Mixed hit + miss lookups
		var hits, misses uint32
		for q := 0; q < 3000; q++ {
			if (q % 3) != 0 {
				idx := (q * 19) % nKeys
				if v, ok := gCuckoo.Lookup(gKeys[idx]); ok {
					hits++
					h = fnv1a64(h, v)
				}
			} else {
				missK := (splitmix64(&rng) << 12) | 0xFFF
				if _, ok := gCuckoo.Lookup(missK); !ok {
					misses++
				}
			}
		}

		// Delete & replace wave at >95% occupancy
		for i := 0; i < 120; i++ {
			idx := (i * 13) % nKeys
			_ = gCuckoo.Delete(gKeys[idx])
			nk := (splitmix64(&rng) << 12) | uint64(2500+i)
			nv := splitmix64(&rng)
			gKeys[idx] = nk
			gVals[idx] = nv
			_ = gCuckoo.Insert(nk, nv)
		}

		h = fnv1a64(h, uint64(hits)|(uint64(misses)<<32))
		h = fnv1a64(h, uint64(gCuckoo.Evictions)|(uint64(gCuckoo.BfsRuns)<<32))
		h = fnv1a64(h, uint64(gCuckoo.StashAdds)|(uint64(gCuckoo.Promotes)<<16)|(uint64(gCuckoo.MaxDepth)<<32)|(uint64(gCuckoo.Count)<<40))
	}

	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if err := verifyCuckooKat(); err != 0 {
		return err
	}
	return runCuckooWorkload()
}

func main() {}
