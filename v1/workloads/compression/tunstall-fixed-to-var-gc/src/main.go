package main

const (
	MaxInputLen = 8192
	MaxCompLen  = 8192
)

var (
	gTree    TunstallTree
	gRaw     [MaxInputLen]byte
	gComp    [MaxCompLen]byte
	gDecoded [MaxInputLen]byte
)

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func nextRng(s *uint32) uint32 {
	x := *s
	x ^= x << 13
	x ^= x >> 17
	x ^= x << 5
	*s = x
	return x
}

func buildCorpus(kind int, dst []byte) (int, int) {
	rng := uint32(0x19283746 ^ (uint32(kind+1) * 0x9E3779B9))
	n := len(dst)
	switch kind {
	case 0:
		// 4-symbol genomic ACGT stream (60% A, 25% C, 10% G, 5% T), K = 8
		for i := 0; i < n; i++ {
			r := nextRng(&rng) % 100
			if r < 60 {
				dst[i] = 'A'
			} else if r < 85 {
				dst[i] = 'C'
			} else if r < 95 {
				dst[i] = 'G'
			} else {
				dst[i] = 'T'
			}
		}
		return n, 8
	case 1:
		// 8-symbol skewed state machine telemetry, K = 10
		syms := [8]byte{'0', '1', '2', '3', '4', '5', '6', '7'}
		for i := 0; i < n; i++ {
			r := nextRng(&rng) & 127
			if r < 64 {
				dst[i] = syms[0]
			} else if r < 96 {
				dst[i] = syms[1]
			} else if r < 112 {
				dst[i] = syms[2]
			} else if r < 120 {
				dst[i] = syms[3]
			} else {
				dst[i] = syms[4+(r&3)]
			}
		}
		return n, 10
	case 2:
		// 16-symbol opcode stream with strong bias, K = 10
		for i := 0; i < n; i++ {
			r := nextRng(&rng)
			if (r & 1) == 0 {
				dst[i] = 0x10
			} else if (r & 3) == 1 {
				dst[i] = 0x11
			} else if (r & 7) == 3 {
				dst[i] = 0x12
			} else {
				dst[i] = byte(0x13 + ((r >> 4) % 13))
			}
		}
		return n, 10
	default:
		// 24-symbol structured token stream, K = 12
		for i := 0; i < n; i++ {
			r := nextRng(&rng) & 255
			if r < 90 {
				dst[i] = ' '
			} else if r < 150 {
				dst[i] = 'e'
			} else if r < 190 {
				dst[i] = 't'
			} else if r < 215 {
				dst[i] = 'a'
			} else {
				dst[i] = byte('b' + ((r >> 2) % 20))
			}
		}
		return n, 12
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	digest := uint64(0xcbf29ce484222325)

	for kind := 0; kind < 4; kind++ {
		rawLen, codeBits := buildCorpus(kind, gRaw[:MaxInputLen])
		if !gTree.Build(gRaw[:rawLen], codeBits) {
			return 0xDEAD000100000000 | uint64(kind)
		}

		compLen, numCW := gTree.Encode(gRaw[:rawLen], gComp[:])
		if compLen <= 0 || compLen >= rawLen || numCW <= 0 {
			return 0xDEAD000200000000 | (uint64(kind) << 16) | uint64(compLen)
		}

		digest = mix64(digest, uint64(rawLen))
		digest = mix64(digest, uint64(compLen))
		digest = mix64(digest, uint64(numCW))
		digest = mix64(digest, uint64(gTree.numLeaves))
		digest = mix64(digest, uint64(gTree.numNodes))
		digest = mix64(digest, uint64(gTree.phraseTop))

		for i := 0; i < compLen; i++ {
			digest = mix64(digest, uint64(gComp[i]))
		}

		if !gTree.Decode(gComp[:compLen], gDecoded[:], rawLen) {
			return 0xDEAD000300000000 | uint64(kind)
		}

		for i := 0; i < rawLen; i++ {
			if gDecoded[i] != gRaw[i] {
				return 0xDEAD000400000000 | (uint64(kind) << 24) | uint64(i)
			}
			digest = mix64(digest, uint64(gDecoded[i]))
		}
	}

	return digest
}

func main() {}
