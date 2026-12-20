package main

import (
	"math"
	"sort"
)

const numShots = 16

var salvoSpecs [numShots]ProjectileSpec
var salvoResults [numShots]TrajectorySummary

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func quantizeF64(v, scale float64) uint64 {
	q := int64(math.Round(v * scale))
	return uint64(q)
}

func initSalvo() {
	for i := 0; i < numShots; i++ {
		fi := float64(i)
		// Mix of supersonic artillery, heavy mortar, and long-range match projectiles
		isHeavy := (i % 3) == 0
		mass := 0.042 + 0.015*fi
		diam := 0.0127 + 0.001*fi
		speed := 520.0 + 28.0*fi
		elevDeg := 18.0 + 2.8*fi
		spin := 1100.0 + 95.0*fi
		if isHeavy {
			mass = 14.5 + 3.2*fi
			diam = 0.105 + 0.005*fi
			speed = 460.0 + 34.0*fi
			spin = 620.0 + 40.0*fi
		}
		salvoSpecs[i] = ProjectileSpec{
			MassKg:       mass,
			DiameterM:    diam,
			FormFactor:   0.82 + 0.03*float64(i%5),
			MagnusCoeff:  0.0045 + 0.0005*float64(i%4),
			SpinDecay:    0.018 + 0.002*float64(i%3),
			InitSpeed:    speed,
			ElevRad:      elevDeg * math.Pi / 180.0,
			AzimRad:      (float64(i%7) - 3.0) * 0.035,
			InitSpinRadS: spin,
			WindX:        -6.5 + 1.4*float64(i%6),
			WindZ:        4.2 - 1.1*float64(i%5),
			WindShear:    0.35 + 0.08*float64(i%4),
			DragEnabled:  true,
		}
	}
}

func verifyVacuumPhysics() bool {
	// Flat-earth constant-g check approximation: low speed so curvature/g-lapse < 1e-4
	vacSpec := ProjectileSpec{
		MassKg:      1.0,
		DiameterM:   0.05,
		InitSpeed:   120.0,
		ElevRad:     45.0 * math.Pi / 180.0,
		DragEnabled: false,
	}
	res := SolveTrajectoryDOPRI45(99, &vacSpec)
	expectedRange := (120.0 * 120.0 * math.Sin(2.0*vacSpec.ElevRad)) / isaG0
	relErr := math.Abs(res.RangeM-expectedRange) / expectedRange
	if relErr > 1e-3 {
		return false
	}

	// Verify Mach LUT monotonicity across transonic peak
	sub := LookupMachCd(0.6)
	trans := LookupMachCd(1.1)
	sup := LookupMachCd(3.5)
	if !(trans > sub && trans > sup) {
		return false
	}
	return true
}

type byRange []TrajectorySummary

func (a byRange) Len() int           { return len(a) }
func (a byRange) Less(i, j int) bool { return a[i].RangeM < a[j].RangeM }
func (a byRange) Swap(i, j int)      { a[i], a[j] = a[j], a[i] }

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyVacuumPhysics() {
		return 0xDEAD000100000001
	}

	initSalvo()
	for i := 0; i < numShots; i++ {
		salvoResults[i] = SolveTrajectoryDOPRI45(i, &salvoSpecs[i])
	}

	// Sort results by impact range using Go stdlib sort.Sort (zero reflection)
	sort.Sort(byRange(salvoResults[:]))

	h := uint64(0xcbf29ce484222325)
	for i := 0; i < numShots; i++ {
		r := &salvoResults[i]
		h = mix64(h, uint64(r.ID))
		h = mix64(h, quantizeF64(r.RangeM, 100.0))
		h = mix64(h, quantizeF64(r.CrossrangeM, 100.0))
		h = mix64(h, quantizeF64(r.ApogeeM, 100.0))
		h = mix64(h, quantizeF64(r.FlightTimeS, 1000.0))
		h = mix64(h, quantizeF64(r.ImpactSpeedMS, 1000.0))
		h = mix64(h, quantizeF64(r.ImpactMach, 10000.0))
		h = mix64(h, uint64(r.AcceptedSteps))
		h = mix64(h, uint64(r.RejectedSteps))
	}
	return h
}

func main() {}
