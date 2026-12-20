package main

import (
	"encoding/binary"
	"math/bits"
)

const totalKeys = 7400 // ~90.3% load factor in 8192 slots

var (
	vf   VacuumFilter
	keys [totalKeys]uint64
)

func fnvMix64(h, v uint64) uint64 {
	for i := 0; i < 8; i++ {
		h ^= (v >> uint(i*8)) & 0xFF
		h *= 1099511628211
	}
	return h
}

func verifyKAT() bool {
	// Verify semi-sorted 44-bit round-trip across edge combinations.
	cases := [4][4]uint16{
		{0, 0, 0, 0},
		{1, 15, 255, 4095},
		{4095, 1024, 512, 1},
		{17, 17, 3000, 0},
	}
	for c := 0; c < 4; c++ {
		in := cases[c]
		packed := packBucket44(in)
		out := unpackBucket44(packed)
		sort4(&in)
		if out != in {
			return false
		}
	}

	vf.Reset(0x123456789ABCDEF0)
	for i := uint64(1); i <= 32; i++ {
		if !vf.Insert(i * 0x9E3779B97F4A7C15) {
			return false
		}
	}
	for i := uint64(1); i <= 32; i++ {
		if !vf.Lookup(i * 0x9E3779B97F4A7C15) {
			return false
		}
	}
	for i := uint64(1); i <= 16; i++ {
		if !vf.Delete(i * 0x9E3779B97F4A7C15) {
			return false
		}
	}
	for i := uint64(1); i <= 16; i++ {
		if vf.Lookup(i * 0x9E3779B97F4A7C15) {
			return false
		}
	}
	for i := uint64(17); i <= 32; i++ {
		if !vf.Lookup(i * 0x9E3779B97F4A7C15) {
			return false
		}
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	initSemiSort()
	if !verifyKAT() {
		return 0xDEAD0001
	}

	vf.Reset(0xCAFEBABE13579BDF)

	// Generate distinct odd keys (LSB = 1) so probe keys (LSB = 0) are strictly disjoint.
	rng := uint64(0x2468ACE113579BDF)
	for i := 0; i < totalKeys; i++ {
		rng = hash64(rng + uint64(i)*0x9E3779B97F4A7C15 + 1)
		keys[i] = rng | 1
	}

	// Phase 1: Insert 7400 keys (~90.3% load factor).
	for i := 0; i < totalKeys; i++ {
		if !vf.Insert(keys[i]) {
			return 0xDEAD0010 + uint64(i)
		}
	}
	if vf.count != totalKeys {
		return 0xDEAD0020
	}

	// Verify 0 false negatives across all 7400 keys.
	for i := 0; i < totalKeys; i++ {
		if !vf.Lookup(keys[i]) {
			return 0xDEAD0030 + uint64(i)
		}
	}

	// Phase 2: Delete first 3000 keys, verify they are gone while remaining 4400 stay present.
	const delCount = 3000
	for i := 0; i < delCount; i++ {
		if !vf.Delete(keys[i]) {
			return 0xDEAD0040 + uint64(i)
		}
	}
	for i := delCount; i < totalKeys; i++ {
		if !vf.Lookup(keys[i]) {
			return 0xDEAD0050 + uint64(i)
		}
	}

	// Phase 3: Re-insert replacement keys up to ~92% load.
	const addCount = 3150
	for i := 0; i < addCount; i++ {
		k := hash64(keys[i] ^ 0xF0F0F0F0F0F0F0F0) | 1
		keys[i] = k
		if !vf.Insert(k) {
			return 0xDEAD0060 + uint64(i)
		}
	}

	// Verify 0 false negatives for all active keys (replacement + retained).
	for i := 0; i < addCount; i++ {
		if !vf.Lookup(keys[i]) {
			return 0xDEAD0070
		}
	}
	for i := delCount; i < totalKeys; i++ {
		if !vf.Lookup(keys[i]) {
			return 0xDEAD0080
		}
	}

	// Phase 4: Probe 10,000 disjoint keys (even LSB) and verify expected low FP rate.
	fpCount := uint64(0)
	var pState uint64 = 0x1122334455667788
	for i := 0; i < 10000; i++ {
		pState = hash64(pState + 1)
		probe := pState &^ uint64(1)
		if vf.Lookup(probe) {
			fpCount++
		}
	}
	// With 12-bit fingerprints and 8 slots checked (~8/4095 ~= 0.195%), expect ~20 FPs.
	if fpCount > 80 {
		return 0xDEAD0090 + fpCount
	}

	h := uint64(14695981039346656037)
	h = fnvMix64(h, uint64(vf.count))
	h = fnvMix64(h, vf.kicks)
	h = fnvMix64(h, fpCount)
	var tmp [8]byte
	for i := 0; i < bitWordsCap; i += 4 {
		w := vf.words[i]
		binary.LittleEndian.PutUint64(tmp[:], w)
		h = fnvMix64(h, binary.LittleEndian.Uint64(tmp[:])^uint64(bits.OnesCount64(w)))
	}
	return h
}

func main() {}
