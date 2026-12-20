package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
)

var gGrid FilmGrid

func hashFloat64(h interface{ Write([]byte) (int, error) }, v float64) {
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], math.Float64bits(v))
	_, _ = h.Write(buf[:])
}

func hashUint64(h interface{ Write([]byte) (int, error) }, v uint64) {
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], v)
	_, _ = h.Write(buf[:])
}

func verifyAxisymmetricSpreading() bool {
	p := FilmParams{
		Dx:         0.25,
		Dt:         0.0012,
		Precursor:  0.02,
		Capillary:  0.015,
		SlopeDrive: 0.0,
	}
	gGrid.InitMound(23.5, 23.5, 6.5, 0.95, 0.02)
	m0 := gGrid.Measure(p.Dx, 0.05)

	for step := 0; step < 80; step++ {
		gGrid.Step(p)
	}
	m1 := gGrid.Measure(p.Dx, 0.05)

	// Verify exact mass conservation, non-negativity, peak flattening, and radial growth
	relMassErr := math.Abs(m1.TotalMass-m0.TotalMass) / m0.TotalMass
	if relMassErr > 1e-11 || m1.MinHeight < 0.0 {
		return false
	}
	if m1.MaxHeight >= m0.MaxHeight || m1.RmsRadius <= m0.RmsRadius {
		return false
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyAxisymmetricSpreading() {
		return 0xDEAD0001
	}

	h := fnv.New64a()

	// Case 1: Axisymmetric viscous droplet relaxation (honey / silicone oil spreading)
	p1 := FilmParams{
		Dx:         0.25,
		Dt:         0.0012,
		Precursor:  0.02,
		Capillary:  0.015,
		SlopeDrive: 0.0,
	}
	gGrid.InitMound(23.5, 23.5, 7.0, 0.90, 0.02)
	mInit := gGrid.Measure(p1.Dx, 0.05)
	for step := 0; step < 180; step++ {
		gGrid.Step(p1)
		if (step & 31) == 31 {
			m := gGrid.Measure(p1.Dx, 0.05)
			hashFloat64(h, m.MaxHeight)
			hashFloat64(h, m.RmsRadius)
			hashUint64(h, uint64(m.WettedArea))
		}
	}
	mEnd1 := gGrid.Measure(p1.Dx, 0.05)
	if math.Abs(mEnd1.TotalMass-mInit.TotalMass)/mInit.TotalMass > 1e-11 {
		return 0xDEAD0002
	}

	// Case 2: Bimodal oil slick coalescence flowing down an inclined plane
	p2 := FilmParams{
		Dx:         0.25,
		Dt:         0.0010,
		Precursor:  0.025,
		Capillary:  0.020,
		SlopeDrive: 0.45,
	}
	gGrid.InitMound(15.0, 19.0, 6.0, 0.85, 0.025)
	gGrid.AddMound(24.0, 28.0, 5.5, 0.75)
	mInit2 := gGrid.Measure(p2.Dx, 0.05)
	for step := 0; step < 160; step++ {
		gGrid.Step(p2)
		if (step & 31) == 31 {
			m := gGrid.Measure(p2.Dx, 0.05)
			hashFloat64(h, m.CenterX)
			hashFloat64(h, m.RmsRadius)
		}
	}
	mEnd2 := gGrid.Measure(p2.Dx, 0.05)
	if math.Abs(mEnd2.TotalMass-mInit2.TotalMass)/mInit2.TotalMass > 1e-11 {
		return 0xDEAD0003
	}
	if mEnd2.CenterX <= mInit2.CenterX {
		return 0xDEAD0004
	}

	for y := 0; y < GridN; y += 4 {
		for x := 0; x < GridN; x += 4 {
			hashFloat64(h, gGrid.H[idx(x, y)])
		}
	}

	return h.Sum64()
}
