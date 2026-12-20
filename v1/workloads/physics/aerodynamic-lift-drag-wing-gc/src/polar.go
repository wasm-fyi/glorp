package main

import "math"

type PolarEntry struct {
	AlphaDeg float64
	Cl       float64
	Cd       float64
	Cm       float64
}

type AirfoilID int

const (
	AirfoilNACA0012 AirfoilID = iota
	AirfoilNACA2412
	AirfoilSupercritical
)

// Tabulated attached-to-stall airfoil polars (Re ~ 3e6)
var polarNACA0012 = [13]PolarEntry{
	{-16.0, -1.12, 0.1450, 0.045},
	{-12.0, -1.24, 0.0320, 0.012},
	{-8.0, -0.88, 0.0135, 0.000},
	{-4.0, -0.44, 0.0072, 0.000},
	{-2.0, -0.22, 0.0058, 0.000},
	{0.0, 0.00, 0.0054, 0.000},
	{2.0, 0.22, 0.0058, 0.000},
	{4.0, 0.44, 0.0072, 0.000},
	{8.0, 0.88, 0.0135, 0.000},
	{12.0, 1.24, 0.0320, -0.012},
	{15.0, 1.36, 0.0680, -0.028},
	{16.0, 1.12, 0.1450, -0.045},
	{20.0, 0.92, 0.3100, -0.095},
}

var polarNACA2412 = [13]PolarEntry{
	{-16.0, -0.96, 0.1550, 0.010},
	{-12.0, -1.02, 0.0340, -0.035},
	{-8.0, -0.64, 0.0125, -0.048},
	{-4.0, -0.20, 0.0070, -0.050},
	{-2.0, 0.02, 0.0061, -0.050},
	{0.0, 0.24, 0.0060, -0.050},
	{2.0, 0.46, 0.0066, -0.050},
	{4.0, 0.68, 0.0080, -0.050},
	{8.0, 1.10, 0.0145, -0.048},
	{12.0, 1.44, 0.0330, -0.055},
	{15.0, 1.54, 0.0720, -0.072},
	{17.0, 1.26, 0.1650, -0.105},
	{21.0, 0.98, 0.3350, -0.145},
}

var polarSupercritical = [13]PolarEntry{
	{-14.0, -0.82, 0.1300, -0.025},
	{-10.0, -0.78, 0.0280, -0.085},
	{-6.0, -0.34, 0.0110, -0.092},
	{-2.0, 0.10, 0.0068, -0.095},
	{0.0, 0.32, 0.0064, -0.095},
	{2.0, 0.54, 0.0068, -0.095},
	{4.0, 0.76, 0.0078, -0.095},
	{6.0, 0.98, 0.0102, -0.094},
	{10.0, 1.36, 0.0210, -0.090},
	{13.0, 1.58, 0.0440, -0.098},
	{15.0, 1.42, 0.1150, -0.125},
	{18.0, 1.12, 0.2400, -0.155},
	{22.0, 0.95, 0.3800, -0.180},
}

func evalPolar(id AirfoilID, alphaDeg float64, reynolds float64, linearOnly bool) (cl, cd, cm float64) {
	if linearOnly {
		// Ideal thin-airfoil linear response for elliptic span efficiency validation
		aRad := alphaDeg * (math.Pi / 180.0)
		cl = 2.0 * math.Pi * aRad
		cd = 0.0055 + 0.004*cl*cl
		cm = 0.0
		return
	}

	var tbl *[13]PolarEntry
	switch id {
	case AirfoilNACA0012:
		tbl = &polarNACA0012
	case AirfoilNACA2412:
		tbl = &polarNACA2412
	default:
		tbl = &polarSupercritical
	}

	minA := tbl[0].AlphaDeg
	maxA := tbl[12].AlphaDeg

	if alphaDeg >= minA && alphaDeg <= maxA {
		for i := 0; i < 12; i++ {
			if alphaDeg <= tbl[i+1].AlphaDeg {
				span := tbl[i+1].AlphaDeg - tbl[i].AlphaDeg
				t := (alphaDeg - tbl[i].AlphaDeg) / span
				cl = tbl[i].Cl + t*(tbl[i+1].Cl-tbl[i].Cl)
				cd = tbl[i].Cd + t*(tbl[i+1].Cd-tbl[i].Cd)
				cm = tbl[i].Cm + t*(tbl[i+1].Cm-tbl[i].Cm)
				break
			}
		}
	} else {
		// Post-stall Viterna-Corrigan flat-plate continuation
		aRad := alphaDeg * (math.Pi / 180.0)
		sinA := math.Sin(aRad)
		cosA := math.Cos(aRad)
		cdMax := 1.85
		cl = 0.5*cdMax*math.Sin(2.0*aRad) + 0.12*cosA
		cd = 0.015 + cdMax*sinA*sinA
		cm = -0.22 * sinA
	}

	// Reynolds skin-friction scaling on profile drag (reference Re = 3e6)
	if reynolds > 1e4 {
		reScale := math.Pow(3.0e6/reynolds, 0.18)
		cd *= 0.65 + 0.35*reScale
	}
	return
}
