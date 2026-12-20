package main

import "math"

var gLbm ThermalLBM

func mix64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	h ^= h >> 33
	return h
}

func runThermalConvection(ra, pr float64, steps int, h uint64) (uint64, bool) {
	gLbm.Init(ra, pr)
	alpha := (gLbm.tauG - 0.5) / 3.0

	var initMass float64
	for i := 0; i < NC; i++ {
		initMass += gLbm.rho[i]
	}

	for step := 0; step < steps; step++ {
		if !gLbm.CollideStep() {
			return 0xDEAD0001, false
		}
		gLbm.StreamAndBoundaries()

		if step == 80 || step == steps-1 {
			m := gLbm.ComputeMetrics(alpha)
			if math.Abs(m.TotalMass-initMass) > 1.0 {
				return 0xDEAD0002, false
			}
			if m.MinTemp < -0.25 || m.MaxTemp > 1.25 {
				return 0xDEAD0003, false
			}
			h = mix64(h, uint64(quantI32(m.KineticEnergy, 1e6)))
			h = mix64(h, uint64(quantI32(m.NusseltNumber, 1e5)))
			h = mix64(h, uint64(quantI32(m.Enstrophy, 1e6)))
			h = mix64(h, m.FieldDigest)
		}
	}
	return h, true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	h := uint64(14695981039346656037)

	// Regime 1: Moderate Rayleigh-Benard convection (Ra = 3e4, Pr = 0.71)
	var ok bool
	h, ok = runThermalConvection(30000.0, 0.71, 160, h)
	if !ok {
		return h
	}

	// Regime 2: Higher-Rayleigh vigorous thermal plumes (Ra = 8e4, Pr = 1.0)
	h, ok = runThermalConvection(80000.0, 1.0, 160, h)
	if !ok {
		return h
	}

	return h
}

func main() {}
