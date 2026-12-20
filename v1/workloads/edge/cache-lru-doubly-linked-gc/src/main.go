package main

import (
	"encoding/binary"
	"hash/fnv"
)

var gCache LRUCache

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func verifyLRUInvariants() bool {
	gCache.Reset(3, 100)
	gCache.Put(1, 10, 30)
	gCache.Put(2, 20, 30)
	gCache.Put(3, 30, 30)
	// Touch key 1 -> order MRU..LRU is [1, 3, 2]
	v, ok := gCache.Get(1)
	if !ok || v != 10 {
		return false
	}
	// Insert key 4 -> evicts key 2
	gCache.Put(4, 40, 30)
	if _, ok := gCache.Get(2); ok {
		return false
	}
	// Budget eviction: Put key 5 of size 75 -> must evict both 3 and 1 to keep total <= 100
	gCache.Put(5, 50, 75)
	if _, ok := gCache.Get(3); ok {
		return false
	}
	if !gCache.VerifyIntegrity() {
		return false
	}
	// Delete key 5
	if !gCache.Delete(5) || !gCache.VerifyIntegrity() {
		return false
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyLRUInvariants() {
		return 0xDEAD0001
	}

	// Capacity 384 entries, 256 KiB byte budget
	gCache.Reset(384, 256*1024)

	hasher := fnv.New64a()
	var keyBuf [8]byte
	var rng uint64 = 0x9E3779B97F4A7C15
	var h uint64 = 14695981039346656037

	for step := uint32(0); step < 16384; step++ {
		rng = rng*6364136223846793005 + 1442695040888963407

		// Skewed hot set (0..191), warm set (192..767), scan burst every 2048 steps
		var rawID uint64
		sel := (rng >> 32) % 100
		if (step&2047) >= 1600 && (step&2047) < 1760 {
			// Sequential scan burst of unique keys
			rawID = 50000 + uint64(step)
		} else if sel < 65 {
			rawID = (rng >> 40) % 192
		} else if sel < 90 {
			rawID = 192 + ((rng >> 40) % 576)
		} else {
			rawID = 768 + ((rng >> 40) % 1280)
		}

		binary.LittleEndian.PutUint64(keyBuf[:], rawID)
		hasher.Reset()
		_, _ = hasher.Write(keyBuf[:])
		key := hasher.Sum64()

		op := (rng >> 24) & 31
		if op == 0 {
			gCache.Delete(key)
		} else {
			val, found := gCache.Get(key)
			if found {
				h = mix64(h, val)
				if op == 1 {
					// Periodic object refresh with altered payload & size
					sz := uint32(256 + ((rng >> 12) & 4095))
					gCache.Put(key, val^0xA5A5A5A5, sz)
				}
			} else {
				sz := uint32(192 + ((rng >> 8) % 8192))
				newVal := (key ^ uint64(step)) * 0x9e3779b185ebca87
				gCache.Put(key, newVal, sz)
				h = mix64(h, uint64(sz))
			}
		}
	}

	if !gCache.VerifyIntegrity() {
		return 0xDEAD0002
	}

	h = mix64(h, uint64(gCache.hits))
	h = mix64(h, uint64(gCache.misses))
	h = mix64(h, uint64(gCache.evictions))
	h = mix64(h, uint64(gCache.byteEvicts))
	h = mix64(h, uint64(gCache.count))
	h = mix64(h, uint64(gCache.usedBytes))

	cur := gCache.head
	for cur != nullIdx {
		h = mix64(h, gCache.nodes[cur].key^gCache.nodes[cur].val)
		cur = gCache.nodes[cur].next
	}
	return h
}

func main() {}
