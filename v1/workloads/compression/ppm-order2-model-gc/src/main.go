package main

const (
	MaxPayloadLen = 6144
	MaxCompLen    = 12288
)

var (
	gModel   PPMModel
	gEnc     ArithEncoder
	gDec     ArithDecoder
	gRaw     [MaxPayloadLen]byte
	gComp    [MaxCompLen]byte
	gDecoded [MaxPayloadLen]byte
)

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	digest := uint64(0xcbf29ce484222325)

	for kind := 0; kind < 4; kind++ {
		var rawLen int
		switch kind {
		case 0:
			rawLen = buildTelemetryCorpus(gRaw[:])
		case 1:
			rawLen = buildMarkovProseCorpus(gRaw[:])
		case 2:
			rawLen = buildBytecodeCorpus(gRaw[:5120])
		default:
			rawLen = buildWaveformCorpus(gRaw[:5120])
		}

		compLen := gModel.Compress(gRaw[:rawLen], gComp[:], &gEnc)
		if compLen <= 0 || compLen > MaxCompLen || compLen >= rawLen {
			return 0xDEAD000100000000 | (uint64(kind) << 16) | uint64(compLen)
		}

		digest = mix64(digest, uint64(rawLen))
		digest = mix64(digest, uint64(compLen))
		digest = mix64(digest, uint64(gModel.order2Count))
		digest = mix64(digest, uint64(gModel.escapeCount))
		digest = mix64(digest, uint64(gModel.orderM1Hits))

		for i := 0; i < compLen; i++ {
			digest = mix64(digest, uint64(gComp[i]))
		}

		gModel.Decompress(gComp[:compLen], gDecoded[:], rawLen, &gDec)

		for i := 0; i < rawLen; i++ {
			if gDecoded[i] != gRaw[i] {
				return 0xDEAD000200000000 | (uint64(kind) << 24) | uint64(i)
			}
			digest = mix64(digest, uint64(gDecoded[i]))
		}
	}

	return digest
}

func main() {}
