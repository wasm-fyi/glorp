package main

import "encoding/binary"

var (
	benchSponge  Sponge
	benchPayload [16384]byte
	benchXOF     [512]byte
)

func mix64(h uint64, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func foldBytes(h uint64, b []byte) uint64 {
	i := 0
	for i+8 <= len(b) {
		h = mix64(h, binary.LittleEndian.Uint64(b[i:i+8]))
		i += 8
	}
	for i < len(b) {
		h = mix64(h, uint64(b[i]))
		i++
	}
	return h
}

func fillPattern(dst []byte, seed uint64) {
	s := seed
	for i := range dst {
		s += 0x9e3779b97f4a7c15
		z := s
		z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ^ (z >> 27)) * 0x94d049bb133111eb
		z ^= z >> 31
		dst[i] = byte(z >> 24)
	}
}

//export benchmark
func benchmark() uint64 {
	if !verifyFIPS202Vectors(&benchSponge) {
		return 0xdead000100000001
	}

	digest := uint64(0xcbf29ce484222325)
	var out32 [32]byte
	var out64 [64]byte
	var streamOut [64]byte

	lengths := [5]int{71, 136, 513, 4096, 16384}
	chunks := [5]int{13, 37, 135, 256, 509}

	for idx, n := range lengths {
		msg := benchPayload[:n]
		fillPattern(msg, 0x243f6a8885a308d3^(uint64(idx)*0x9e3779b97f4a7c15))

		// One-shot vs chunked streaming SHA3-256
		sha3_256(&benchSponge, msg, &out32)
		benchSponge.Init(rateSHA3_256, dsSHA3)
		step := chunks[idx]
		for off := 0; off < n; {
			end := off + step
			if end > n {
				end = n
			}
			benchSponge.Absorb(msg[off:end])
			off = end
		}
		benchSponge.Squeeze(streamOut[:32])
		if !eqBytes(out32[:], streamOut[:32]) {
			return 0xdead000200000000 | uint64(idx)
		}
		digest = foldBytes(digest, out32[:])

		// SHA3-512
		sha3_512(&benchSponge, msg, &out64)
		digest = foldBytes(digest, out64[:])

		// Multi-block XOF squeezing across rate boundaries for SHAKE128 & SHAKE256
		shake128(&benchSponge, msg, benchXOF[:])
		digest = foldBytes(digest, benchXOF[:])

		// Incremental squeeze check on SHAKE256
		shake256(&benchSponge, msg, benchXOF[:384])
		benchSponge.Init(rateSHAKE256, dsSHAKE)
		benchSponge.Absorb(msg)
		var part [384]byte
		benchSponge.Squeeze(part[:100])
		benchSponge.Squeeze(part[100:250])
		benchSponge.Squeeze(part[250:])
		if !eqBytes(benchXOF[:384], part[:]) {
			return 0xdead000300000000 | uint64(idx)
		}
		digest = foldBytes(digest, part[:])
	}

	return digest
}

func main() {}
