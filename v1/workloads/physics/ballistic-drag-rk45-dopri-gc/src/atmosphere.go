package main

import "math"

// ISA 1976 International Standard Atmosphere layers up to 47 km
type isaLayer struct {
	baseAlt   float64
	baseTemp  float64
	basePress float64
	lapseRate float64
}

const (
	isaGamma = 1.4
	isaR     = 287.05287
	isaG0    = 9.80665
	earthRad = 6371000.0
)

var isaLayers = [4]isaLayer{
	{baseAlt: 0.0, baseTemp: 288.15, basePress: 101325.0, lapseRate: -0.0065},
	{baseAlt: 11000.0, baseTemp: 216.65, basePress: 22632.06, lapseRate: 0.0},
	{baseAlt: 20000.0, baseTemp: 216.65, basePress: 5474.889, lapseRate: 0.0010},
	{baseAlt: 32000.0, baseTemp: 228.65, basePress: 868.0187, lapseRate: 0.0028},
}

type AirState struct {
	Density    float64
	SpeedSound float64
	TempK      float64
}

func SampleISA(altitudeM float64) AirState {
	h := altitudeM
	if h < 0.0 {
		h = 0.0
	} else if h > 47000.0 {
		h = 47000.0
	}

	idx := 0
	if h >= 32000.0 {
		idx = 3
	} else if h >= 20000.0 {
		idx = 2
	} else if h >= 11000.0 {
		idx = 1
	}

	layer := isaLayers[idx]
	dh := h - layer.baseAlt
	var temp, press float64
	if layer.lapseRate == 0.0 {
		temp = layer.baseTemp
		press = layer.basePress * math.Exp(-isaG0*dh/(isaR*temp))
	} else {
		temp = layer.baseTemp + layer.lapseRate*dh
		expPow := -isaG0 / (isaR * layer.lapseRate)
		press = layer.basePress * math.Pow(temp/layer.baseTemp, expPow)
	}
	rho := press / (isaR * temp)
	sound := math.Sqrt(isaGamma * isaR * temp)
	return AirState{
		Density:    rho,
		SpeedSound: sound,
		TempK:      temp,
	}
}

type machPoint struct {
	mach float64
	cd   float64
}

// G7-inspired ballistic Mach drag LUT (subsonic plateau, transonic rise, supersonic decay)
var machCdLUT = [18]machPoint{
	{0.00, 0.1198},
	{0.50, 0.1197},
	{0.70, 0.1235},
	{0.85, 0.1412},
	{0.925, 0.1984},
	{0.975, 0.2965},
	{1.025, 0.3821},
	{1.10, 0.3982},
	{1.20, 0.3845},
	{1.40, 0.3489},
	{1.75, 0.2981},
	{2.10, 0.2624},
	{2.50, 0.2335},
	{3.00, 0.2072},
	{3.50, 0.1886},
	{4.00, 0.1751},
	{4.50, 0.1649},
	{5.00, 0.1570},
}

func LookupMachCd(mach float64) float64 {
	if mach <= machCdLUT[0].mach {
		return machCdLUT[0].cd
	}
	last := len(machCdLUT) - 1
	if mach >= machCdLUT[last].mach {
		return machCdLUT[last].cd
	}

	// Binary search bracket in LUT
	lo := 0
	hi := last
	for hi-lo > 1 {
		mid := (lo + hi) >> 1
		if machCdLUT[mid].mach <= mach {
			lo = mid
		} else {
			hi = mid
		}
	}
	p0 := machCdLUT[lo]
	p1 := machCdLUT[hi]
	t := (mach - p0.mach) / (p1.mach - p0.mach)
	// Hermite smoothstep blend for C1 continuity across transonic knee
	s := t * t * (3.0 - 2.0*t)
	return p0.cd + (p1.cd-p0.cd)*s
}

func WindAtAltitude(alt float64, baseWindX, baseWindZ, shearAngle float64) (wx, wy, wz float64) {
	if alt < 0.0 {
		alt = 0.0
	}
	// Power-law atmospheric boundary layer + altitude shear rotation
	scale := math.Pow((alt+10.0)/10.0, 0.16)
	if scale > 3.2 {
		scale = 3.2
	}
	angle := shearAngle * math.Min(alt/12000.0, 1.0)
	c := math.Cos(angle)
	s := math.Sin(angle)
	rx := baseWindX*c - baseWindZ*s
	rz := baseWindX*s + baseWindZ*c
	return rx * scale, 0.0, rz * scale
}
