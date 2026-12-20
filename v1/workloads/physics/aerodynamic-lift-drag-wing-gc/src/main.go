package main

import "math"

func fnv1a64U64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xff
		h *= 1099511628211
	}
	return h
}

func quantU64(v float64, scale float64) uint64 {
	return uint64(int64(math.Round(v * scale)))
}

func verifyGolden() uint64 {
	// 1. Symmetric NACA-0012 untwisted wing at alpha = 0 deg -> zero lift & zero induced drag
	symWing := WingPlanform{
		Span:       10.0,
		RootChord:  1.4,
		TipChord:   0.8,
		TwistTip:   0.0,
		SweepDeg:   0.0,
		Elliptic:   false,
		LinearAero: false,
		Airfoil:    AirfoilNACA0012,
	}
	r0 := computeWingAerodynamics(symWing, 0.0, 60.0, 1.225)
	if math.Abs(r0.CL) > 1e-10 || math.Abs(r0.CM) > 1e-10 || r0.CDi > 1e-10 {
		panic("symmetric zero-lift check failed")
	}

	// 2. Elliptic wing in linear regime -> Oswald span efficiency e == 1.0
	ellipticWing := WingPlanform{
		Span:       12.0,
		RootChord:  1.5,
		TipChord:   0.0,
		TwistTip:   0.0,
		SweepDeg:   0.0,
		Elliptic:   true,
		LinearAero: true,
		Airfoil:    AirfoilNACA0012,
	}
	rEll := computeWingAerodynamics(ellipticWing, 5.0, 70.0, 1.225)
	if math.Abs(rEll.SpanEff-1.0) > 0.015 {
		panic("elliptic span efficiency check failed")
	}

	// 3. Stall physics check: deep stall at 20 deg has much higher drag & lower CL than peak
	rCruise := computeWingAerodynamics(symWing, 4.0, 60.0, 1.225)
	rPeak := computeWingAerodynamics(symWing, 15.0, 60.0, 1.225)
	rStall := computeWingAerodynamics(symWing, 22.0, 60.0, 1.225)
	if rStall.CD <= 5.0*rCruise.CD || rStall.CL >= rPeak.CL {
		panic("stall physics check failed")
	}

	h := uint64(14695981039346656037)
	h = fnv1a64U64(h, quantU64(rEll.CL, 65536.0))
	h = fnv1a64U64(h, quantU64(rEll.SpanEff, 65536.0))
	h = fnv1a64U64(h, quantU64(rStall.CD, 65536.0))
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	h := verifyGolden()

	wings := [3]WingPlanform{
		// Sailplane high-AR cambered wing
		{Span: 18.0, RootChord: 1.05, TipChord: 0.45, TwistTip: -2.5, SweepDeg: 2.0, Elliptic: false, LinearAero: false, Airfoil: AirfoilNACA2412},
		// Swept supercritical transport wing
		{Span: 34.0, RootChord: 5.4, TipChord: 1.6, TwistTip: -3.2, SweepDeg: 26.0, Elliptic: false, LinearAero: false, Airfoil: AirfoilSupercritical},
		// Agile aerobatic symmetric wing
		{Span: 8.4, RootChord: 1.6, TipChord: 1.0, TwistTip: 0.0, SweepDeg: 5.0, Elliptic: false, LinearAero: false, Airfoil: AirfoilNACA0012},
	}
	speeds := [3]float64{38.0, 215.0, 82.0}
	rhos := [3]float64{1.18, 0.46, 1.225}

	for wIdx := 0; wIdx < 3; wIdx++ {
		w := wings[wIdx]
		v := speeds[wIdx]
		rho := rhos[wIdx]
		for a := -4; a <= 22; a += 2 {
			alpha := float64(a) + 0.25*float64(wIdx)
			res := computeWingAerodynamics(w, alpha, v, rho)
			h = fnv1a64U64(h, quantU64(res.CL, 32768.0))
			h = fnv1a64U64(h, quantU64(res.CD, 32768.0))
			h = fnv1a64U64(h, quantU64(res.CM, 32768.0))
			h = fnv1a64U64(h, quantU64(res.LiftN, 16.0))
			h = fnv1a64U64(h, quantU64(res.RootBendNm, 8.0))
			h = fnv1a64U64(h, quantU64(res.StalledFrac, 4096.0))
		}
	}

	return h
}

func main() {}
