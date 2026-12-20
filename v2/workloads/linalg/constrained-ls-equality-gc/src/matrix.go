package main

import "math"

const (
	MaxM = 96
	MaxN = 48
	MaxP = 16
)

type Workspace struct {
	A     [MaxM * MaxN]float64
	C     [MaxP * MaxN]float64
	B     [MaxM]float64
	D     [MaxP]float64
	CT    [MaxN * MaxP]float64
	Q     [MaxN * MaxN]float64
	AQ2   [MaxM * MaxN]float64
	B2    [MaxM]float64
	Y1    [MaxP]float64
	Y2    [MaxN]float64
	X0    [MaxN]float64
	X     [MaxN]float64
	Lam   [MaxP]float64
	WorkN [MaxN]float64
	WorkM [MaxM]float64
	HV    [MaxM]float64
}

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fnvMixU64(h uint64, v uint64) uint64 {
	h ^= v
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func fnvMixF64(h uint64, x float64) uint64 {
	scaled := x * 1e6
	var q int64
	if scaled >= 0.0 {
		q = int64(scaled + 0.5)
	} else {
		q = int64(scaled - 0.5)
	}
	return fnvMixU64(h, uint64(q))
}

func vecNorm2(v []float64) float64 {
	sum := 0.0
	for i := 0; i < len(v); i++ {
		sum += v[i] * v[i]
	}
	return math.Sqrt(sum)
}
