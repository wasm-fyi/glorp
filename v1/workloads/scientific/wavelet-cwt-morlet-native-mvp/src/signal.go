package main

import "math"

const (
	SigN      = 512
	LogSigN   = 9
	NumScales = 48
	SampleFs  = 512.0
	Omega0    = 6.0
)

type CWTWorkspace struct {
	Signal     [SigN]float64
	SigFftRe   [SigN]float64
	SigFftIm   [SigN]float64
	WorkRe     [SigN]float64
	WorkIm     [SigN]float64
	TwCos      [SigN]float64
	TwSin      [SigN]float64
	BitRev     [SigN]uint16
	Scales     [NumScales]float64
	ScaleFreqs [NumScales]float64
	Scalogram  [NumScales][SigN]float64
	PhaseMap   [NumScales][SigN]float64
	DpScore    [NumScales]float64
	DpPrev     [NumScales]float64
	DpBack     [SigN][NumScales]int8
	Ridge1     [SigN]int16
	Ridge2     [SigN]int16
}

var gWS CWTWorkspace

func (ws *CWTWorkspace) synthesizeChirpSignal() {
	dt := 1.0 / SampleFs
	mean := 0.0
	for i := 0; i < SigN; i++ {
		t := float64(i) * dt

		// Component 1: Linear chirp from 18 Hz to 145 Hz
		f0 := 18.0
		k1 := 127.0
		c1 := math.Cos(2.0 * math.Pi * (f0*t + 0.5*k1*t*t))

		// Component 2: Hyperbolic/quadratic downward chirp from 195 Hz -> 60 Hz
		f2 := 195.0
		c2 := 0.72 * math.Cos(2.0*math.Pi*(f2*t-45.0*t*t*t))

		// Component 3: Gabor wavepacket burst at t=0.34s, f=92 Hz
		dt1 := t - 0.34
		g1 := 1.15 * math.Exp(-dt1*dt1/(2.0*0.045*0.045)) * math.Cos(2.0*math.Pi*92.0*dt1)

		// Component 4: Gabor burst at t=0.73s, f=44 Hz
		dt2 := t - 0.73
		g2 := 0.95 * math.Exp(-dt2*dt2/(2.0*0.055*0.055)) * math.Cos(2.0*math.Pi*44.0*dt2)

		// Deterministic pseudo-noise floor via trigonometric mix
		noise := 0.04*math.Sin(float64(i)*1.73205) + 0.03*math.Cos(float64(i)*2.64575)

		// Smooth cosine edge taper (5% on each end)
		win := 1.0
		if i < 24 {
			win = 0.5 * (1.0 - math.Cos(math.Pi*float64(i)/24.0))
		} else if i >= SigN-24 {
			win = 0.5 * (1.0 - math.Cos(math.Pi*float64(SigN-1-i)/24.0))
		}

		v := win * (c1 + c2 + g1 + g2 + noise)
		ws.Signal[i] = v
		mean += v
	}

	mean /= float64(SigN)
	for i := 0; i < SigN; i++ {
		ws.Signal[i] -= mean
	}
}
