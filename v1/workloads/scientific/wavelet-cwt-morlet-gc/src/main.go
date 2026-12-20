package main

import (
	"encoding/binary"
	"math"
)

func fnv1aU64(h, v uint64) uint64 {
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], v)
	for i := 0; i < 8; i++ {
		h ^= uint64(buf[i])
		h *= 1099511628211
	}
	return h
}

func hashQuantized(h uint64, v, scale float64) uint64 {
	q := uint64(int64(math.Round(v * scale)))
	return fnv1aU64(h, q)
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gWS.initFFT()
	gWS.synthesizeChirpSignal()
	gWS.computeMorletCWT()
	p1 := gWS.extractRidgeDP(&gWS.Ridge1, false, nil)
	_ = gWS.extractRidgeDP(&gWS.Ridge2, true, &gWS.Ridge1)
	stats := gWS.computeStats(p1)

	h := uint64(14695981039346656037)
	h = hashQuantized(h, stats.TotalEnergy, 1e4)
	h = hashQuantized(h, stats.WaveletEntropy, 1e6)
	h = hashQuantized(h, stats.Ridge1MeanFreq, 1e4)
	h = hashQuantized(h, stats.Ridge2MeanFreq, 1e4)
	h = hashQuantized(h, stats.Ridge1MeanPower, 1e4)

	for t := 0; t < SigN; t += 4 {
		r1 := int(gWS.Ridge1[t])
		r2 := int(gWS.Ridge2[t])
		h = fnv1aU64(h, uint64(r1))
		h = fnv1aU64(h, uint64(r2))
		h = hashQuantized(h, gWS.Scalogram[r1][t], 1e5)
		h = hashQuantized(h, gWS.PhaseMap[r1][t], 1e6)
	}

	// Cross-scale energy profile
	for s := 0; s < NumScales; s++ {
		bandE := 0.0
		for t := 0; t < SigN; t++ {
			bandE += gWS.Scalogram[s][t]
		}
		h = hashQuantized(h, bandE, 1e4)
	}

	return h
}

func main() {}
