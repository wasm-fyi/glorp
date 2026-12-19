package main

import "math"

const NumStations = 32

type WingPlanform struct {
	Span       float64 // wingspan b (m)
	RootChord  float64 // c_root (m)
	TipChord   float64 // c_tip (m)
	TwistTip   float64 // washout at tip (deg, usually negative)
	SweepDeg   float64 // quarter-chord sweep (deg)
	Elliptic   bool    // true -> c(theta) = c_root * sin(theta)
	LinearAero bool    // true -> thin-airfoil 2*pi*alpha model
	Airfoil    AirfoilID
}

type WingResult struct {
	CL          float64
	CDi         float64
	CDp         float64
	CD          float64
	CM          float64
	SpanEff     float64
	LiftN       float64
	DragN       float64
	RootBendNm  float64
	StalledFrac float64
}

// Static buffers so TinyGo leaking GC performs zero allocations inside benchmark().
var (
	gTheta   [NumStations]float64
	gY       [NumStations]float64
	gChord   [NumStations]float64
	gTwist   [NumStations]float64
	gGamma   [NumStations]float64
	gAlphaI  [NumStations]float64
	gCl      [NumStations]float64
	gCd      [NumStations]float64
	gCm      [NumStations]float64
	gFourier [NumStations]float64
)

func computeWingAerodynamics(w WingPlanform, alphaDeg float64, airspeed float64, rho float64) WingResult {
	b := w.Span
	halfB := 0.5 * b
	sweepRad := w.SweepDeg * (math.Pi / 180.0)
	cosSweep := math.Cos(sweepRad)
	tanSweep := math.Tan(sweepRad)
	qDyn := 0.5 * rho * airspeed * airspeed
	nu := 1.46e-5 // kinematic viscosity of air (m^2/s)

	area := 0.0
	dTheta := math.Pi / float64(NumStations)

	for i := 0; i < NumStations; i++ {
		th := (float64(i) + 0.5) * dTheta
		sinTh := math.Sin(th)
		cosTh := math.Cos(th)
		y := -halfB * cosTh
		eta := math.Abs(y) / halfB

		var c float64
		if w.Elliptic {
			c = w.RootChord * sinTh
		} else {
			c = w.RootChord + (w.TipChord-w.RootChord)*eta
		}

		gTheta[i] = th
		gY[i] = y
		gChord[i] = c
		gTwist[i] = w.TwistTip * eta
		gGamma[i] = 0.0
		gAlphaI[i] = 0.0

		// dy = (b/2) * sin(theta) * dTheta
		dy := halfB * sinTh * dTheta
		area += c * dy
	}

	ar := (b * b) / area
	mac := area / b

	// Nonlinear Prandtl lifting-line fixed-point iteration via Glauert Fourier modes
	const maxIter = 45
	const relax = 0.35
	for iter := 0; iter < maxIter; iter++ {
		// Discrete sine transform for Fourier coefficients A_m:
		// Gamma(theta) = 2 * b * V * sum_{m=1}^{N} A_m * sin(m * theta)
		for m := 1; m <= NumStations; m++ {
			sum := 0.0
			fm := float64(m)
			for i := 0; i < NumStations; i++ {
				sum += gGamma[i] * math.Sin(fm*gTheta[i])
			}
			gFourier[m-1] = (2.0 / float64(NumStations)) * sum / (2.0 * b * airspeed)
		}

		maxDiff := 0.0
		for i := 0; i < NumStations; i++ {
			th := gTheta[i]
			sinTh := math.Sin(th)
			indRad := 0.0
			for m := 1; m <= NumStations; m++ {
				indRad += float64(m) * gFourier[m-1] * math.Sin(float64(m)*th)
			}
			indRad /= sinTh
			gAlphaI[i] = indRad

			alphaEffDeg := (alphaDeg+gTwist[i])*cosSweep - indRad*(180.0/math.Pi)
			re := (airspeed * cosSweep * gChord[i]) / nu
			cl, cd, cm := evalPolar(w.Airfoil, alphaEffDeg, re, w.LinearAero)
			cl *= cosSweep * cosSweep

			gCl[i] = cl
			gCd[i] = cd
			gCm[i] = cm

			gammaTarget := 0.5 * airspeed * gChord[i] * cl
			gammaNew := (1.0-relax)*gGamma[i] + relax*gammaTarget
			diff := math.Abs(gammaNew - gGamma[i])
			if diff > maxDiff {
				maxDiff = diff
			}
			gGamma[i] = gammaNew
		}

		if maxDiff < 1e-7 && iter >= 6 {
			break
		}
	}

	// Spanwise integration for total forces and moments
	var liftSum, cdiSum, cdpSum, cmSum, bendSum, stallArea float64
	for i := 0; i < NumStations; i++ {
		sinTh := math.Sin(gTheta[i])
		dy := halfB * sinTh * dTheta
		c := gChord[i]
		cl := gCl[i]
		cd := gCd[i]
		cm := gCm[i]
		ind := gAlphaI[i]
		yAbs := math.Abs(gY[i])

		liftSum += c * cl * dy
		cdiSum += c * cl * ind * dy
		cdpSum += c * cd * dy

		// Pitching moment contribution from airfoil Cm_ac and swept-arm lift offset
		xArm := yAbs * tanSweep
		cmSum += c * (c*cm - cl*xArm) * dy

		if gY[i] >= 0.0 {
			bendSum += qDyn * c * cl * yAbs * dy
		}

		alphaEff := alphaDeg + gTwist[i] - ind*(180.0/math.Pi)
		if math.Abs(alphaEff) > 15.0 {
			stallArea += c * dy
		}
	}

	clTot := liftSum / area
	cdiTot := cdiSum / area
	cdpTot := cdpSum / area
	cdTot := cdiTot + cdpTot
	cmTot := cmSum / (area * mac)

	spanEff := 1.0
	if cdiTot > 1e-12 && math.Abs(clTot) > 1e-9 {
		spanEff = (clTot * clTot) / (math.Pi * ar * cdiTot)
	}

	return WingResult{
		CL:          clTot,
		CDi:         cdiTot,
		CDp:         cdpTot,
		CD:          cdTot,
		CM:          cmTot,
		SpanEff:     spanEff,
		LiftN:       qDyn * area * clTot,
		DragN:       qDyn * area * cdTot,
		RootBendNm:  bendSum,
		StalledFrac: stallArea / area,
	}
}
