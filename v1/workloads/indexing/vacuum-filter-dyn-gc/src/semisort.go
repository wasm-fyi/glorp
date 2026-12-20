package main

// Semi-sorted 4-slot 12-bit fingerprint bucket compression.
// Each slot holds a 12-bit fingerprint in [0..4095] (0 = empty).
// Sorting the 4 slots (s0 <= s1 <= s2 <= s3) causes the 4 high nibbles
// (h0 <= h1 <= h2 <= h3 in 0..15) to have C(16+4-1, 4) = 3876 < 4096 combinations.
// Encoding the sorted 4 high nibbles into 12 bits + 4 low bytes (32 bits) = 44 bits/bucket.

const numSemiSortCodes = 3876

var (
	semiDecode [numSemiSortCodes]uint16 // packed 4x 4-bit nibbles: h0 | (h1<<4) | (h2<<8) | (h3<<12)
	semiReady  bool
)

func initSemiSort() {
	if semiReady {
		return
	}
	idx := 0
	for h0 := 0; h0 < 16; h0++ {
		for h1 := h0; h1 < 16; h1++ {
			for h2 := h1; h2 < 16; h2++ {
				for h3 := h2; h3 < 16; h3++ {
					semiDecode[idx] = uint16((h0 << 12) | (h1 << 8) | (h2 << 4) | h3)
					idx++
				}
			}
		}
	}
	semiReady = true
}

func encodeSemiSortNibbles(packed uint16) uint16 {
	// Binary search over sorted semiDecode table (3876 entries -> <= 12 comparisons).
	lo, hi := 0, numSemiSortCodes-1
	for lo <= hi {
		mid := (lo + hi) >> 1
		v := semiDecode[mid]
		if v == packed {
			return uint16(mid)
		}
		if v < packed {
			lo = mid + 1
		} else {
			hi = mid - 1
		}
	}
	return 0
}

// sort4 sorts 4 uint16 fingerprints in ascending order using a 5-comparator network.
func sort4(s *[4]uint16) {
	if s[0] > s[1] {
		s[0], s[1] = s[1], s[0]
	}
	if s[2] > s[3] {
		s[2], s[3] = s[3], s[2]
	}
	if s[0] > s[2] {
		s[0], s[2] = s[2], s[0]
	}
	if s[1] > s[3] {
		s[1], s[3] = s[3], s[1]
	}
	if s[1] > s[2] {
		s[1], s[2] = s[2], s[1]
	}
}

// packBucket44 packs 4 12-bit fingerprints into 44 bits inside a uint64.
func packBucket44(slots [4]uint16) uint64 {
	sort4(&slots)
	h0 := (slots[0] >> 8) & 0xF
	h1 := (slots[1] >> 8) & 0xF
	h2 := (slots[2] >> 8) & 0xF
	h3 := (slots[3] >> 8) & 0xF
	nibbles := (h0 << 12) | (h1 << 8) | (h2 << 4) | h3
	code := uint64(encodeSemiSortNibbles(nibbles))
	lo := uint64(slots[0]&0xFF) |
		(uint64(slots[1]&0xFF) << 8) |
		(uint64(slots[2]&0xFF) << 16) |
		(uint64(slots[3]&0xFF) << 24)
	return code | (lo << 12)
}

func unpackBucket44(word uint64) [4]uint16 {
	code := uint32(word & 0xFFF)
	if code >= numSemiSortCodes {
		code = 0
	}
	nibbles := semiDecode[code]
	var out [4]uint16
	out[0] = (((nibbles >> 12) & 0xF) << 8) | uint16((word>>12)&0xFF)
	out[1] = (((nibbles >> 8) & 0xF) << 8) | uint16((word>>20)&0xFF)
	out[2] = (((nibbles >> 4) & 0xF) << 8) | uint16((word>>28)&0xFF)
	out[3] = ((nibbles & 0xF) << 8) | uint16((word>>36)&0xFF)
	return out
}
