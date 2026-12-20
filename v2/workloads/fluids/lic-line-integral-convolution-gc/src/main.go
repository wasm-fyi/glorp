package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
)

//go:wasmexport benchmark
func benchmark() uint64 {
	initKernels()
	initNoiseAndField()

	// Two-pass Cabral-Leedom Line Integral Convolution with contrast enhancement
	runLICPass(&gNoise, &gLic1, LicSteps1, gHanningWeights1[:])
	contrastStretch(&gLic1)
	runLICPass(&gLic1, &gLic2, LicSteps2, gHanningWeights2[:])
	contrastStretch(&gLic2)

	h := fnv.New64a()
	var buf [8]byte
	sum := 0.0
	for i := 0; i < GridSize; i++ {
		v := gLic2[i]
		sum += v
		binary.LittleEndian.PutUint64(buf[:], math.Float64bits(v))
		_, _ = h.Write(buf[:])
	}

	if sum <= 100.0 || math.IsNaN(sum) {
		return 0
	}
	return h.Sum64()
}

func main() {}
