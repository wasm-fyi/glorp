package main

import (
	"encoding/binary"
	"math"
)

const (
	DecayParams   = 3584 // 2D weight matrices
	NoDecayParams = 512  // LayerNorm scales and biases
	TotalParams   = DecayParams + NoDecayParams
	NumSteps      = 48
)

var (
	gParams [TotalParams]float32
	gTarget [TotalParams]float32
	gCurv   [TotalParams]float32
	gGrads  [TotalParams]float32
	gM      [TotalParams]float32
	gV      [TotalParams]float32
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fnv64Bytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

func fnv64F32(h uint64, v float32) uint64 {
	var buf [4]byte
	binary.LittleEndian.PutUint32(buf[:], math.Float32bits(v))
	return fnv64Bytes(h, buf[:])
}

func fnv64F64(h uint64, v float64) uint64 {
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], math.Float64bits(v))
	return fnv64Bytes(h, buf[:])
}

func initTensors() {
	rng := uint64(0x4144_414D_575F_2026)
	for i := 0; i < TotalParams; i++ {
		r1 := float64(splitmix64(&rng)>>11) / float64(uint64(1)<<53)
		r2 := float64(splitmix64(&rng)>>11) / float64(uint64(1)<<53)
		r3 := float64(splitmix64(&rng)>>11) / float64(uint64(1)<<53)

		gParams[i] = float32((r1 - 0.5) * 2.0)
		gTarget[i] = float32((r2 - 0.5) * 0.8)
		gCurv[i] = float32(0.4 + 1.8*r3)
		gGrads[i] = 0
		gM[i] = 0
		gV[i] = 0
	}
}

// computeGradients evaluates a coupled ill-conditioned quadratic + sinusoidal loss
// with periodic gradient spikes to exercise global L2 gradient clipping.
func computeGradients(step int) float64 {
	var loss float64
	spike := 1.0
	if step%11 == 5 {
		spike = 6.5
	}
	for i := 0; i < TotalParams; i++ {
		diff := float64(gParams[i] - gTarget[i])
		c := float64(gCurv[i])
		couple := 0.0
		if i+1 < TotalParams {
			couple = 0.12 * float64(gParams[i+1]-gParams[i])
		}
		grad := (c*diff - couple + 0.05*math.Sin(float64(gParams[i])*3.0)) * spike
		gGrads[i] = float32(grad)
		loss += 0.5 * c * diff * diff
	}
	return loss / float64(TotalParams)
}

func verifyGoldenAdamW() bool {
	var p = [2]float32{1.0, -2.0}
	var g = [2]float32{3.0, -4.0} // global L2 norm = 5.0
	var m = [2]float32{0.0, 0.0}
	var v = [2]float32{0.0, 0.0}
	cfg := AdamWConfig{
		BaseLR:      0.1,
		MinLR:       0.001,
		Beta1:       0.9,
		Beta2:       0.999,
		Eps:         1e-8,
		WeightDecay: 0.01,
		MaxGradNorm: 2.5, // clip scale = 2.5 / (5.0 + 1e-6) ~ 0.5
		WarmupSteps: 1,
		TotalSteps:  10,
	}
	lr, norm, scale := FusedAdamWStep(p[:], g[:], m[:], v[:], 1, 1, cfg)
	if math.Abs(lr-0.1) > 1e-9 || math.Abs(norm-5.0) > 1e-6 || math.Abs(scale-0.5) > 1e-5 {
		return false
	}
	// Check bias-corrected step-1 update magnitude (~0.1 for both params) and weight decay on p[0]
	if p[0] >= 0.905 || p[0] <= 0.895 {
		return false
	}
	if p[1] >= -1.895 || p[1] <= -1.905 {
		return false
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyGoldenAdamW() {
		return 0xDEAD0001
	}

	initTensors()
	cfg := AdamWConfig{
		BaseLR:      3e-2,
		MinLR:       1e-4,
		Beta1:       0.9,
		Beta2:       0.999,
		Eps:         1e-8,
		WeightDecay: 0.02,
		MaxGradNorm: 2.0,
		WarmupSteps: 8,
		TotalSteps:  NumSteps,
	}

	h := uint64(14695981039346656037)
	initialLoss := 0.0
	finalLoss := 0.0

	for step := 1; step <= NumSteps; step++ {
		loss := computeGradients(step)
		if step == 1 {
			initialLoss = loss
		}
		lr, gradNorm, clipScale := FusedAdamWStep(
			gParams[:], gGrads[:], gM[:], gV[:],
			DecayParams, step, cfg,
		)
		h = fnv64F64(h, lr)
		h = fnv64F64(h, gradNorm)
		h = fnv64F64(h, clipScale)
		h = fnv64F64(h, loss)
		finalLoss = loss
	}

	if !(finalLoss < initialLoss*0.5) {
		return 0xDEAD0002
	}

	for i := 0; i < TotalParams; i++ {
		h = fnv64F32(h, gParams[i])
		if (i & 7) == 0 {
			h = fnv64F32(h, gM[i])
			h = fnv64F32(h, gV[i])
		}
	}
	return h
}

func main() {}
