package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
)

func mixF64(h interface{ Write([]byte) (int, error) }, v float64) {
	if v == 0.0 {
		v = 0.0
	}
	var b [8]byte
	binary.LittleEndian.PutUint64(b[:], math.Float64bits(v))
	_, _ = h.Write(b[:])
}

func mixU32(h interface{ Write([]byte) (int, error) }, v uint32) {
	var b [4]byte
	binary.LittleEndian.PutUint32(b[:], v)
	_, _ = h.Write(b[:])
}

func runSMCBench() uint64 {
	h := fnv.New64a()
	kinds := [3]ModelKind{ModelKitagawa1D, ModelBearingsOnly2D, ModelStochVol1D}

	for idx, kind := range kinds {
		data := GenerateStateSpaceData(kind, 0x534D433230323600+uint64(idx)*7717)
		res := RunBootstrapSMC(data, 0x9E3779B97F4A7C15+uint64(idx)*9973)

		if math.IsNaN(res.LogMarginalLik) || math.IsNaN(res.RMSE) || res.ResampleCount == 0 {
			return 0xDEAD0001 + uint64(idx)
		}

		mixF64(h, res.LogMarginalLik)
		mixF64(h, res.RMSE)
		mixF64(h, res.MeanNeff)
		mixF64(h, res.FinalQ05)
		mixF64(h, res.FinalQ50)
		mixF64(h, res.FinalQ95)
		mixU32(h, uint32(res.ResampleCount))
		for j := 0; j < data.Dim; j++ {
			mixF64(h, res.FinalMean[j])
		}
	}

	return h.Sum64()
}

//export benchmark
func benchmark() uint64 {
	return runSMCBench()
}

func main() {}
