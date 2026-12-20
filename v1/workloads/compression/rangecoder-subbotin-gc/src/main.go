package main

const (
	MaxStreamLen = 8192
	MaxCompCap   = 12288
)

var (
	gEnc     SubbotinEncoder
	gDec     SubbotinDecoder
	gModels  [4]AdaptiveModel
	gRaw     [MaxStreamLen]byte
	gComp    [MaxCompCap]byte
	gDecoded [MaxStreamLen]byte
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

func generateStream(kind int, dst []byte) int {
	rng := uint32(0x243F6A88 ^ (uint32(kind+1) * 0x9E3779B9))
	n := len(dst)
	switch kind {
	case 0:
		// Skewed geometric symbol distribution (simulates MTF / quantized residuals)
		for i := 0; i < n; i++ {
			r := nextRng(&rng)
			if (r & 3) != 0 {
				dst[i] = byte(r & 3)
			} else if (r & 15) != 0 {
				dst[i] = byte(4 + ((r >> 4) & 15))
			} else {
				dst[i] = byte((r >> 8) & 255)
			}
		}
	case 1:
		// ASCII structured CSV telemetry with high context correlation
		pos := 0
		for row := 0; pos+28 < n; row++ {
			r := nextRng(&rng)
			dst[pos+0] = 's'
			dst[pos+1] = 'e'
			dst[pos+2] = 'n'
			dst[pos+3] = byte('0' + (row & 7))
			dst[pos+4] = ','
			dst[pos+5] = byte('0' + ((r >> 2) % 10))
			dst[pos+6] = byte('0' + ((r >> 6) % 10))
			dst[pos+7] = byte('0' + ((r >> 10) % 10))
			dst[pos+8] = ','
			if (r & 1) == 0 {
				copy(dst[pos+9:], "OK,")
				pos += 12
			} else {
				copy(dst[pos+9:], "HI,")
				pos += 12
			}
			dst[pos] = '\n'
			pos++
		}
		return pos
	case 2:
		// Sparse 1-bit / 0x00 & 0xFF boundary test (tests carryless clamping thoroughly)
		for i := 0; i < n; i++ {
			r := nextRng(&rng)
			if (r % 11) == 0 {
				dst[i] = 0xFF
			} else if (r % 7) == 0 {
				dst[i] = 0x01
			} else {
				dst[i] = 0x00
			}
		}
	case 3:
		// Bimodal non-stationary stream: switches distribution halfway to exercise rescaling
		half := n / 2
		for i := 0; i < half; i++ {
			r := nextRng(&rng)
			dst[i] = byte('A' + (r & 7))
		}
		for i := half; i < n; i++ {
			r := nextRng(&rng)
			dst[i] = byte(200 + (r & 15))
		}
	default:
		// Uniform pseudo-random incompressible stress test (verifies expansion safety)
		for i := 0; i < n; i++ {
			dst[i] = byte(nextRng(&rng) >> 24)
		}
	}
	return n
}

//go:wasmexport benchmark
func benchmark() uint64 {
	digest := uint64(0xcbf29ce484222325)

	// Use 4-context order-1-nibble adaptive models (selected by prevByte >> 6)
	for kind := 0; kind < 5; kind++ {
		rawLen := generateStream(kind, gRaw[:MaxStreamLen])

		for c := 0; c < 4; c++ {
			gModels[c].Reset(12)
		}
		gEnc.Reset(gComp[:])

		prev := byte(0)
		for i := 0; i < rawLen; i++ {
			ctx := prev >> 6
			sym := gRaw[i]
			cum, freq, tot := gModels[ctx].GetRange(sym)
			gEnc.Encode(cum, freq, tot)
			gModels[ctx].Update(sym)
			prev = sym
		}
		compLen := gEnc.Finish()
		if compLen <= 0 || compLen > MaxCompCap {
			return 0xDEAD000100000000 | uint64(compLen)
		}
		// Compressible streams (kinds 0..3) must shrink significantly
		if kind < 4 && compLen >= rawLen {
			return 0xDEAD000200000000 | (uint64(kind) << 16) | uint64(compLen)
		}

		digest = mix64(digest, uint64(rawLen))
		digest = mix64(digest, uint64(compLen))
		for c := 0; c < 4; c++ {
			digest = mix64(digest, uint64(gModels[c].rescaleCount))
		}
		for i := 0; i < compLen; i++ {
			digest = mix64(digest, uint64(gComp[i]))
		}

		for c := 0; c < 4; c++ {
			gModels[c].Reset(12)
		}
		gDec.Reset(gComp[:compLen])

		prev = 0
		for i := 0; i < rawLen; i++ {
			ctx := prev >> 6
			sym := gDec.DecodeSymbol(&gModels[ctx])
			gModels[ctx].Update(sym)
			gDecoded[i] = sym
			prev = sym
			if sym != gRaw[i] {
				return 0xDEAD000300000000 | (uint64(kind) << 24) | uint64(i)
			}
			digest = mix64(digest, uint64(sym))
		}
	}

	return digest
}

func main() {}
