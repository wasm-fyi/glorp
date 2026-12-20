package main

import (
	"encoding/binary"
	"math"
)

var gWS AlibiWorkspace

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func synthEmbeddings(ws *AlibiWorkspace, seqLen, dModel int, seed uint64) {
	rng := seed
	for t := 0; t < seqLen; t++ {
		off := t * dModel
		for c := 0; c < dModel; c++ {
			rng ^= rng << 13
			rng ^= rng >> 7
			rng ^= rng << 17
			u := float64(int16(rng>>48)) / 32768.0
			wave := 0.45 * math.Sin(0.11*float64(t)+0.23*float64(c))
			ws.X[off+c] = wave + 0.35*u
		}
	}
}

func verifyKAT() uint64 {
	var slopes [MaxHeads]float64
	// 1. Power-of-2 slopes for H=8: m_0 = 0.5, ratio = 0.5
	ComputeAlibiSlopes(8, slopes[:8])
	if math.Abs(slopes[0]-0.5) > 1e-12 || math.Abs(slopes[7]-1.0/256.0) > 1e-12 {
		return 0xDEAD0001
	}
	for h := 0; h < 7; h++ {
		if math.Abs(slopes[h+1]/slopes[h]-0.5) > 1e-12 {
			return 0xDEAD0002
		}
	}

	// 2. Non-power-of-2 slopes for H=12: strictly positive and bounded
	ComputeAlibiSlopes(12, slopes[:12])
	for h := 0; h < 12; h++ {
		if !(slopes[h] > 0.0 && slopes[h] < 1.0) {
			return 0xDEAD0003
		}
	}

	// 3. Causal attention row-sum invariant + KV-cache step equivalence
	ResetWorkspace(&gWS)
	synthEmbeddings(&gWS, 24, 128, 0xA11B10001)
	ProjectQKV(&gWS, 24, 128, 0xA11B10002)
	rowErr := ForwardCausalAlibi(&gWS, 24, 8, 16)
	if rowErr > 1e-11 {
		return 0xDEAD0004
	}

	StepKVCacheAlibi(&gWS, 19, 8, 16)
	baseOff := 19 * 128
	for c := 0; c < 128; c++ {
		if math.Abs(gWS.KvStepO[c]-gWS.AttnOut[baseOff+c]) > 1e-11 {
			return 0xDEAD0005
		}
	}
	return 0
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if err := verifyKAT(); err != 0 {
		return err
	}

	type cfg struct {
		seqLen  int
		nHeads  int
		headDim int
		seed    uint64
	}
	configs := [3]cfg{
		{seqLen: 64, nHeads: 8, headDim: 32, seed: 0x9E3779B97F4A7C15},
		{seqLen: 48, nHeads: 12, headDim: 20, seed: 0xBF58476D1CE4E5B9},
		{seqLen: 32, nHeads: 16, headDim: 16, seed: 0x94D049BB133111EB},
	}

	h := uint64(14695981039346656037)
	var buf8 [8]byte

	for p := 0; p < 3; p++ {
		c := configs[p]
		dModel := c.nHeads * c.headDim
		ResetWorkspace(&gWS)
		synthEmbeddings(&gWS, c.seqLen, dModel, c.seed)
		ProjectQKV(&gWS, c.seqLen, dModel, c.seed^0x55AA55AA)

		rowErr := ForwardCausalAlibi(&gWS, c.seqLen, c.nHeads, c.headDim)
		h = fnv1a64(h, uint64(math.Round(rowErr*1e12)))

		// Also verify incremental KV-cache step at last position and fold into checksum
		StepKVCacheAlibi(&gWS, c.seqLen-1, c.nHeads, c.headDim)
		for k := 0; k < dModel; k++ {
			q := int32(math.Round(gWS.KvStepO[k] * 4096.0))
			h = fnv1a64(h, uint64(int64(q)))
		}

		// Quantize normalized attention outputs using sign-extending int16 clamping
		total := c.seqLen * dModel
		for i := 0; i+3 < total; i += 4 {
			for lane := 0; lane < 4; lane++ {
				v := int32(gWS.Out[i+lane] * 8192.0)
				if v > 32767 {
					v = 32767
				} else if v < -32767 {
					v = -32767
				}
				s16 := int16(v)
				binary.LittleEndian.PutUint16(buf8[lane*2:], uint16(s16))
			}
			h = fnv1a64(h, binary.LittleEndian.Uint64(buf8[:]))
		}
	}

	return h
}

func main() {}
