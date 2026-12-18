package main

const (
	numKeys      = 1536
	maxKeyLen    = 256
	indexBuckets = 4096
)

var (
	gKeyBuf  [maxKeyLen]byte
	gBuckets [indexBuckets]uint64
)

func xorshift64(s *uint64) uint64 {
	x := *s
	x ^= x << 13
	x ^= x >> 7
	x ^= x << 17
	*s = x
	return x
}

func mixChecksum(acc, val uint64) uint64 {
	acc ^= val
	acc *= 0x9e3779b97f4a7c15
	acc ^= acc >> 30
	acc *= 0xbf58476d1ce4e5b9
	acc ^= acc >> 27
	return acc
}

func verifyVectors() bool {
	// MurmurHash3_x64_128 known test vectors:
	// "" with seed 0 -> (0, 0)
	h1, h2 := MurmurHash3X64_128(nil, 0)
	if h1 != 0 || h2 != 0 {
		return false
	}
	// "" with seed 1 -> (0x4610abe56eff5cb5, 0x51622daa78f83583)
	h1, h2 = MurmurHash3X64_128(nil, 1)
	if h1 != 0x4610abe56eff5cb5 || h2 != 0x51622daa78f83583 {
		return false
	}
	// "The quick brown fox jumps over the lazy dog" with seed 0
	fox := []byte("The quick brown fox jumps over the lazy dog")
	h1, h2 = MurmurHash3X64_128(fox, 0)
	if h1 != 0xe34bbc7bbc071b6c || h2 != 0x7a433ca9c49a9347 {
		return false
	}
	// CityHash64("") == cityK2
	if CityHash64(nil) != cityK2 {
		return false
	}
	return true
}

//go:export benchmark
func benchmark() uint64 {
	if !verifyVectors() {
		return 0xDEAD0001
	}

	for i := 0; i < indexBuckets; i++ {
		gBuckets[i] = 0
	}

	rng := uint64(0x243f6a8885a308d3)
	acc := uint64(0x13198a2e03707344)

	// Hash variable-length keys across all tail/branch regimes (0..255 bytes)
	// and populate a SwissTable/open-addressed hash index using MurmurHash3_x64_128 + CityHash64.
	for i := 0; i < numKeys; i++ {
		var keyLen int
		if i < 256 {
			// Exercise every exact length 0..255
			keyLen = i
		} else {
			r := int(xorshift64(&rng) % 100)
			if r < 45 {
				keyLen = int(xorshift64(&rng) % 17)
			} else if r < 75 {
				keyLen = 17 + int(xorshift64(&rng)%48)
			} else {
				keyLen = 65 + int(xorshift64(&rng)%(maxKeyLen-65))
			}
		}

		for j := 0; j < keyLen; j++ {
			gKeyBuf[j] = byte(xorshift64(&rng) >> ((j & 7) * 8))
		}
		key := gKeyBuf[:keyLen]

		seed := (uint32(i) * 0x9e3779b1) ^ uint32(keyLen)
		m1, m2 := MurmurHash3X64_128(key, seed)
		c1 := CityHash64WithSeed(key, m1^uint64(seed))

		// Open-addressed linear probing slot insertion using m1 as primary hash and m2 as tag
		slot := uint(c1) & (indexBuckets - 1)
		probe := 0
		for gBuckets[slot] != 0 && probe < 16 {
			slot = (slot + 1) & (indexBuckets - 1)
			probe++
		}
		gBuckets[slot] ^= m1 ^ (m2 + uint64(probe)) ^ c1

		acc = mixChecksum(acc, m1^m2^c1)
	}

	for i := 0; i < indexBuckets; i += 4 {
		if gBuckets[i] != 0 {
			acc = mixChecksum(acc, gBuckets[i]^uint64(i))
		}
	}

	return acc
}

func main() {}
