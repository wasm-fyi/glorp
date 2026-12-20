package main

import "math"

const (
	nsdfWindowSize = 1024
	nsdfMaxKeys    = 256
	mpmCutoff      = 0.93
	clarityMin     = 0.50
)

type PitchEstimate struct {
	FreqHz    float64
	Clarity   float64
	MidiNote  float64
	Voiced    bool
}

var (
	gNsdfBuf   [nsdfWindowSize]float64
	gKeyMaxTau [nsdfMaxKeys]int
	gKeyMaxVal [nsdfMaxKeys]float64
)

func parabolicInterp(buf []float64, idx int) (float64, float64) {
	if idx <= 0 || idx+1 >= len(buf) {
		return float64(idx), buf[idx]
	}
	y0 := buf[idx-1]
	y1 := buf[idx]
	y2 := buf[idx+1]
	denom := 2.0 * (2.0*y1 - y0 - y2)
	if math.Abs(denom) < 1e-12 {
		return float64(idx), y1
	}
	delta := (y2 - y0) / denom
	if delta > 0.5 {
		delta = 0.5
	} else if delta < -0.5 {
		delta = -0.5
	}
	peakVal := y1 + 0.25*(y2-y0)*delta
	return float64(idx) + delta, peakVal
}

// detectPitchMPM runs the McLeod Pitch Method (MPM) using the Normalized
// Square Difference Function (NSDF) with incremental energy denominator
// and key-maxima parabolic peak interpolation.
func detectPitchMPM(samples []float64, sampleRate float64) PitchEstimate {
	n := len(samples)
	if n > nsdfWindowSize {
		n = nsdfWindowSize
	}

	var totalSq float64
	for i := 0; i < n; i++ {
		s := samples[i]
		totalSq += s * s
	}
	if totalSq < 1e-10 {
		return PitchEstimate{Voiced: false}
	}

	m := 2.0 * totalSq
	gNsdfBuf[0] = 1.0
	maxLag := n - 32
	if maxLag > n/2+128 {
		maxLag = n / 2 + 128
	}
	if maxLag >= n {
		maxLag = n - 1
	}

	for tau := 1; tau <= maxLag; tau++ {
		m -= samples[n-tau]*samples[n-tau] + samples[tau-1]*samples[tau-1]
		if m <= 1e-12 {
			gNsdfBuf[tau] = 0.0
			continue
		}
		var acf float64
		limit := n - tau
		for j := 0; j < limit; j++ {
			acf += samples[j] * samples[j+tau]
		}
		gNsdfBuf[tau] = (2.0 * acf) / m
	}

	// Scan for key maxima in positive lobes after the initial zero-crossing
	tau := 1
	for tau < maxLag && gNsdfBuf[tau] > 0.0 {
		tau++
	}

	numKeys := 0
	var maxKeyVal float64
	for tau < maxLag {
		for tau < maxLag && gNsdfBuf[tau] <= 0.0 {
			tau++
		}
		if tau >= maxLag {
			break
		}
		curMaxTau := tau
		curMaxVal := gNsdfBuf[tau]
		for tau < maxLag && gNsdfBuf[tau] > 0.0 {
			if gNsdfBuf[tau] > curMaxVal {
				curMaxVal = gNsdfBuf[tau]
				curMaxTau = tau
			}
			tau++
		}
		if numKeys < nsdfMaxKeys {
			gKeyMaxTau[numKeys] = curMaxTau
			gKeyMaxVal[numKeys] = curMaxVal
			if curMaxVal > maxKeyVal {
				maxKeyVal = curMaxVal
			}
			numKeys++
		}
	}

	if numKeys == 0 || maxKeyVal < clarityMin {
		return PitchEstimate{Clarity: maxKeyVal, Voiced: false}
	}

	threshold := mpmCutoff * maxKeyVal
	chosenTau := gKeyMaxTau[0]
	for i := 0; i < numKeys; i++ {
		if gKeyMaxVal[i] >= threshold {
			chosenTau = gKeyMaxTau[i]
			break
		}
	}

	if chosenTau <= 1 || chosenTau >= maxLag {
		return PitchEstimate{Clarity: maxKeyVal, Voiced: false}
	}

	interpTau, clarity := parabolicInterp(gNsdfBuf[:maxLag+1], chosenTau)
	if interpTau <= 1.0 {
		return PitchEstimate{Clarity: clarity, Voiced: false}
	}

	freq := sampleRate / interpTau
	midi := 69.0 + 12.0*math.Log2(freq/440.0)
	return PitchEstimate{
		FreqHz:   freq,
		Clarity:  clarity,
		MidiNote: midi,
		Voiced:   clarity >= clarityMin,
	}
}
