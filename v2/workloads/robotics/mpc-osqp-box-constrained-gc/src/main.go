package main

import "math"

var gSolver OsqpSolver

func mix64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	h ^= h >> 33
	return h
}

func quantMix(h uint64, v, scale float64) uint64 {
	s := v * scale
	if s > 2147483000.0 {
		s = 2147483000.0
	} else if s < -2147483000.0 {
		s = -2147483000.0
	}
	q := int32(math.Round(s))
	return mix64(h, uint64(uint32(q)))
}

//go:wasmexport benchmark
func benchmark() uint64 {
	plant := defaultMpcPlant()
	if !gSolver.InitMpcQP(&plant) {
		return 0xDEAD0001
	}
	gSolver.ResetState()

	hash := uint64(14695981039346656037)
	x := [Nx]float64{-1.4, 0.25, 1.1, -0.15}

	const simSteps = 44
	var xRef [Horizon + 1][Nx]float64

	for step := 0; step < simSteps; step++ {
		// Reference trajectory: figure-8 / Lissajous waypoint tracking
		for k := 0; k <= Horizon; k++ {
			t := float64(step+k) * 0.05
			sp, cp := math.Sincos(1.35 * t)
			s2, c2 := math.Sincos(2.70 * t)
			xRef[k][0] = 1.65 * sp
			xRef[k][1] = 1.65 * 1.35 * cp
			xRef[k][2] = 1.20 * s2
			xRef[k][3] = 1.20 * 2.70 * c2
		}

		if step > 0 {
			gSolver.WarmStartShift()
		}
		iters := gSolver.SolveStep(&plant, x, xRef, 55)

		uo := zInputOffset(0)
		u := [Nu]float64{gSolver.z[NEq+uo], gSolver.z[NEq+uo+1]}

		// Deterministic periodic wind/friction disturbance
		dist := [Nx]float64{
			0.0015 * math.Sin(float64(step)*0.41),
			0.008 * math.Cos(float64(step)*0.33),
			-0.0015 * math.Cos(float64(step)*0.29),
			0.008 * math.Sin(float64(step)*0.37),
		}
		x = stepPlant(&plant, x, u, dist)

		// Verify controller stays within safety envelope and remains finite
		if math.IsNaN(x[0]) || math.Abs(x[0]) > 2.8 || math.Abs(x[2]) > 2.8 {
			return 0xDEAD0002 ^ uint64(step)
		}

		for i := 0; i < Nx; i++ {
			hash = quantMix(hash, x[i], 100000.0)
		}
		for i := 0; i < Nu; i++ {
			hash = quantMix(hash, u[i], 100000.0)
		}
		hash = mix64(hash, uint64(iters))
	}

	return hash
}

func main() {}
