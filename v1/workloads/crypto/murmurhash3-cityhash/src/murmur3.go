package main

import "math/bits"

const (
	mmh3C1 uint64 = 0x87c37b91114253d5
	mmh3C2 uint64 = 0x4cf5ad432745937f
)

func fmix64(k uint64) uint64 {
	k ^= k >> 33
	k *= 0xff51afd7ed558ccd
	k ^= k >> 33
	k *= 0xc4ceb9fe1a85ec53
	k ^= k >> 33
	return k
}

func getLE64(b []byte, off int) uint64 {
	return uint64(b[off]) |
		(uint64(b[off+1]) << 8) |
		(uint64(b[off+2]) << 16) |
		(uint64(b[off+3]) << 24) |
		(uint64(b[off+4]) << 32) |
		(uint64(b[off+5]) << 40) |
		(uint64(b[off+6]) << 48) |
		(uint64(b[off+7]) << 56)
}

func getLE32(b []byte, off int) uint32 {
	return uint32(b[off]) |
		(uint32(b[off+1]) << 8) |
		(uint32(b[off+2]) << 16) |
		(uint32(b[off+3]) << 24)
}

// MurmurHash3X64_128 computes the 128-bit MurmurHash3 digest (x64 variant).
func MurmurHash3X64_128(data []byte, seed uint32) (uint64, uint64) {
	n := len(data)
	nblocks := n / 16
	h1 := uint64(seed)
	h2 := uint64(seed)

	for i := 0; i < nblocks; i++ {
		off := i * 16
		k1 := getLE64(data, off)
		k2 := getLE64(data, off+8)

		k1 *= mmh3C1
		k1 = bits.RotateLeft64(k1, 31)
		k1 *= mmh3C2
		h1 ^= k1

		h1 = bits.RotateLeft64(h1, 27)
		h1 += h2
		h1 = h1*5 + 0x52dce729

		k2 *= mmh3C2
		k2 = bits.RotateLeft64(k2, 33)
		k2 *= mmh3C1
		h2 ^= k2

		h2 = bits.RotateLeft64(h2, 31)
		h2 += h1
		h2 = h2*5 + 0x38495ab5
	}

	tail := data[nblocks*16:]
	var k1, k2 uint64
	switch len(tail) {
	case 15:
		k2 ^= uint64(tail[14]) << 48
		fallthrough
	case 14:
		k2 ^= uint64(tail[13]) << 40
		fallthrough
	case 13:
		k2 ^= uint64(tail[12]) << 32
		fallthrough
	case 12:
		k2 ^= uint64(tail[11]) << 24
		fallthrough
	case 11:
		k2 ^= uint64(tail[10]) << 16
		fallthrough
	case 10:
		k2 ^= uint64(tail[9]) << 8
		fallthrough
	case 9:
		k2 ^= uint64(tail[8])
		k2 *= mmh3C2
		k2 = bits.RotateLeft64(k2, 33)
		k2 *= mmh3C1
		h2 ^= k2
		fallthrough
	case 8:
		k1 ^= uint64(tail[7]) << 56
		fallthrough
	case 7:
		k1 ^= uint64(tail[6]) << 48
		fallthrough
	case 6:
		k1 ^= uint64(tail[5]) << 40
		fallthrough
	case 5:
		k1 ^= uint64(tail[4]) << 32
		fallthrough
	case 4:
		k1 ^= uint64(tail[3]) << 24
		fallthrough
	case 3:
		k1 ^= uint64(tail[2]) << 16
		fallthrough
	case 2:
		k1 ^= uint64(tail[1]) << 8
		fallthrough
	case 1:
		k1 ^= uint64(tail[0])
		k1 *= mmh3C1
		k1 = bits.RotateLeft64(k1, 31)
		k1 *= mmh3C2
		h1 ^= k1
	}

	h1 ^= uint64(n)
	h2 ^= uint64(n)

	h1 += h2
	h2 += h1

	h1 = fmix64(h1)
	h2 = fmix64(h2)

	h1 += h2
	h2 += h1

	return h1, h2
}
