package main

import (
	"encoding/binary"
	"encoding/hex"
	"hash/crc32"
)

const BufSize = 4096

var (
	gRaw     [BufSize]byte
	gHex     [BufSize * 2]byte
	gRefHex  [BufSize * 2]byte
	gDecoded [BufSize]byte
)

func splitmix64(s *uint64) uint64 {
	*s += 0x9e3779b97f4a7c15
	z := *s
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func fillDeterministic(buf []byte, seed uint64) {
	rng := seed
	for i := 0; i < len(buf); i += 8 {
		v := splitmix64(&rng)
		if i+8 <= len(buf) {
			binary.LittleEndian.PutUint64(buf[i:i+8], v)
		} else {
			for j := 0; i+j < len(buf); j++ {
				buf[i+j] = byte(v >> uint(j*8))
			}
		}
	}
}

func verifyKAT() bool {
	// 1. Differential test against Go stdlib encoding/hex across boundary lengths
	lengths := []int{0, 1, 15, 16, 17, 31, 32, 33, 63, 64, 127}
	for idx, n := range lengths {
		fillDeterministic(gRaw[:n], 0x1000+uint64(idx)*77)
		HexEncodeSIMD(gRaw[:n], gHex[:n*2], false)
		hex.Encode(gRefHex[:n*2], gRaw[:n])
		for i := 0; i < n*2; i++ {
			if gHex[i] != gRefHex[i] {
				return false
			}
		}
		// Flip selected bytes to uppercase to test case-insensitive SIMD decoding
		for i := 0; i < n*2; i += 3 {
			if gHex[i] >= 'a' && gHex[i] <= 'f' {
				gHex[i] -= 32
			}
		}
		if !HexDecodeSIMD(gHex[:n*2], gDecoded[:n]) {
			return false
		}
		for i := 0; i < n; i++ {
			if gDecoded[i] != gRaw[i] {
				return false
			}
		}
	}

	// 2. Negative KAT: corrupt every single lane 0..31 in a 32-byte SIMD vector with invalid ASCII
	fillDeterministic(gRaw[:16], 0xDEADBEEF)
	HexEncodeSIMD(gRaw[:16], gHex[:32], false)
	badChars := []byte{'/', ':', '@', 'G', '`', 'g', 0x00, 0x7F, 0x80, 0xFF}
	for pos := 0; pos < 32; pos++ {
		orig := gHex[pos]
		for _, bad := range badChars {
			gHex[pos] = bad
			if HexDecodeSIMD(gHex[:32], gDecoded[:16]) {
				return false
			}
		}
		gHex[pos] = orig
	}
	// Odd length must also fail
	if HexDecodeSIMD(gHex[:31], gDecoded[:16]) {
		return false
	}
	return true
}

//export benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	h := uint64(14695981039346656037)
	for round := 0; round < 24; round++ {
		fillDeterministic(gRaw[:], 0x9988776655443322+uint64(round)*0x1111)
		upper := (round & 1) == 1
		HexEncodeSIMD(gRaw[:], gHex[:], upper)

		// Introduce mixed case on every 4th round
		if (round & 3) == 2 {
			for i := 0; i < len(gHex); i += 5 {
				if gHex[i] >= 'a' && gHex[i] <= 'f' {
					gHex[i] -= 32
				}
			}
		}

		if !HexDecodeSIMD(gHex[:], gDecoded[:]) {
			return 0xDEAD0002
		}

		for i := 0; i < BufSize; i++ {
			if gDecoded[i] != gRaw[i] {
				return 0xDEAD0003
			}
		}

		cHex := crc32.ChecksumIEEE(gHex[:])
		cDec := crc32.ChecksumIEEE(gDecoded[:])
		h = fnv1a64(h, uint64(cHex))
		h = fnv1a64(h, uint64(cDec))
	}

	return h
}

func main() {}
