package main

import (
	"encoding/binary"
	"math"
)

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

// summarizeStep returns multiple values (mean density, kinetic energy, leak count)
// exercising Wasm multi-value returns cleanly.
func (s *SimState) summarizeStep() (float64, float64, uint32) {
	rhoSum := 0.0
	ke := 0.0
	for i := int32(0); i < s.NumFluid; i++ {
		rhoSum += s.Fluid[i].Density
		ke += 0.5 * s.Params.Mass * s.Fluid[i].Vel.LenSq()
	}
	return rhoSum / float64(s.NumFluid), ke, s.LeakCount
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gSim.InitScene()

	h := uint64(14695981039346656037)
	var buf [8]byte

	// Mix initial Akinci psi weights into checksum
	for i := int32(0); i < gSim.Boundary.NumTotal; i += 7 {
		binary.LittleEndian.PutUint64(buf[:], math.Float64bits(gSim.Boundary.Parts[i].Psi))
		h = fnv1a64(h, binary.LittleEndian.Uint64(buf[:]))
	}

	const steps = 45
	for step := 0; step < steps; step++ {
		gSim.Step()
		if step%9 == 0 || step == steps-1 {
			avgRho, ke, leaks := gSim.summarizeStep()
			h = fnv1a64(h, math.Float64bits(avgRho))
			h = fnv1a64(h, math.Float64bits(ke))
			h = fnv1a64(h, uint64(leaks))
			h = fnv1a64(h, math.Float64bits(gSim.Boundary.Body.AngleZ))
			h = fnv1a64(h, math.Float64bits(gSim.Boundary.Body.CenterOfMass.X))
		}
	}

	for i := int32(0); i < gSim.NumFluid; i++ {
		p := &gSim.Fluid[i]
		h = fnv1a64(h, math.Float64bits(p.Pos.X))
		h = fnv1a64(h, math.Float64bits(p.Pos.Y))
		h = fnv1a64(h, math.Float64bits(p.Pos.Z))
		h = fnv1a64(h, math.Float64bits(p.Density))
	}

	return h
}

func main() {}
