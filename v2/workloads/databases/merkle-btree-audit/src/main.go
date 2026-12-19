package main

import (
	"encoding/binary"
)

var (
	gRangeProof rangeProof
	gValBuf     [64]byte
)

func xorshift64(x uint64) uint64 {
	x ^= x << 13
	x ^= x >> 7
	x ^= x << 17
	return x
}

func fnv1a64(h, v uint64) uint64 {
	for i := 0; i < 8; i++ {
		h ^= v & 0xFF
		h *= 1099511628211
		v >>= 8
	}
	return h
}

func makePayload(key uint64, epoch uint64) []byte {
	binary.LittleEndian.PutUint64(gValBuf[0:8], key)
	binary.LittleEndian.PutUint64(gValBuf[8:16], epoch)
	binary.LittleEndian.PutUint64(gValBuf[16:24], key*0x9E3779B97F4A7C15^epoch)
	binary.LittleEndian.PutUint64(gValBuf[24:32], ^key+epoch*131)
	return gValBuf[:32]
}

//export benchmark
func benchmark() uint64 {
	gTree.reset()

	hash := uint64(14695981039346656037)
	var insertedKeys [480]uint64
	rng := uint64(0xCAFEBABEDEADBEEF)

	// Phase 1: Insert 480 pseudo-random sparse 64-bit keys (even keys -> odd keys absent)
	for i := 0; i < 480; i++ {
		rng = xorshift64(rng)
		k := ((rng & 0x7FFFFFFF) << 1) // always even
		insertedKeys[i] = k
		payload := makePayload(k, 1)
		gTree.insert(k, payload)
		if i%60 == 59 {
			rh := gTree.rootHash()
			hash = fnv1a64(hash, binary.LittleEndian.Uint64(rh[0:8]))
		}
	}

	// Phase 2: Update a subset of keys with epoch 2 and verify root changes
	prevRoot := gTree.rootHash()
	for i := 0; i < 120; i++ {
		idx := (i * 7) % 480
		k := insertedKeys[idx]
		gTree.insert(k, makePayload(k, 2))
	}
	curRoot := gTree.rootHash()
	if prevRoot == curRoot {
		return 0xDEAD0001
	}
	hash = fnv1a64(hash, binary.LittleEndian.Uint64(curRoot[0:8]))
	hash = fnv1a64(hash, binary.LittleEndian.Uint64(curRoot[24:32]))

	// Phase 3: Verify 64 inclusion proofs (including tamper rejection)
	for i := 0; i < 64; i++ {
		idx := (i * 11) % 480
		k := insertedKeys[idx]
		epoch := uint64(1)
		// Check whether idx was updated in Phase 2
		for j := 0; j < 120; j++ {
			if (j*7)%480 == idx {
				epoch = 2
				break
			}
		}
		payload := makePayload(k, epoch)
		p := gTree.buildPathProof(k)
		if !verifyInclusion(curRoot, k, payload, &p) {
			return 0xDEAD0010 | uint64(i)
		}
		// Tamper test: mutate payload byte
		var badPayload [32]byte
		copy(badPayload[:], payload)
		badPayload[13] ^= 0x01
		if verifyInclusion(curRoot, k, badPayload[:], &p) {
			return 0xDEAD0020 | uint64(i)
		}
		// Tamper test: mutate sibling hash at level 0
		if p.depth > 0 {
			sibSlot := 0
			if p.levels[0].childPos == 0 {
				sibSlot = 1
			}
			p.levels[0].chHashes[sibSlot][0] ^= 0x80
			if verifyInclusion(curRoot, k, payload, &p) {
				return 0xDEAD0030 | uint64(i)
			}
		}
		hash = fnv1a64(hash, uint64(p.depth))
		hash = fnv1a64(hash, k)
	}

	// Phase 4: Verify 64 non-inclusion proofs (odd keys are guaranteed absent)
	for i := 0; i < 64; i++ {
		idx := (i * 13) % 480
		missingKey := insertedKeys[idx] | 1
		np := gTree.buildPathProof(missingKey)
		if !verifyNonInclusion(curRoot, missingKey, &np) {
			return 0xDEAD0040 | uint64(i)
		}
		hash = fnv1a64(hash, missingKey)
		hash = fnv1a64(hash, uint64(np.leafLen))
	}

	// Phase 5: Authenticated range query proofs across multiple intervals
	for q := 0; q < 16; q++ {
		lo := uint64(q) * 0x08000000
		hi := lo + 0x06000000
		gTree.proveRange(lo, hi, &gRangeProof)
		if !verifyRangeProof(curRoot, lo, hi, &gRangeProof) {
			return 0xDEAD0050 | uint64(q)
		}
		hash = fnv1a64(hash, uint64(gRangeProof.numItems))
		hash = fnv1a64(hash, uint64(gRangeProof.numLeaves))
		for i := 0; i < gRangeProof.numItems; i++ {
			hash = fnv1a64(hash, gRangeProof.keys[i])
			hash = fnv1a64(hash, binary.LittleEndian.Uint64(gRangeProof.valHashes[i][0:8]))
		}
	}

	// Cross-check lookup consistency
	for i := 0; i < 32; i++ {
		k := insertedKeys[i*15]
		vh, ok := gTree.lookup(k)
		if !ok {
			return 0xDEAD0060 | uint64(i)
		}
		hash = fnv1a64(hash, binary.LittleEndian.Uint64(vh[0:8]))
	}

	return hash
}

func main() {}
