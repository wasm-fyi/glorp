package main

import "math"

// Classic JP-8000 7-oscillator asymmetric detune offsets
var jpDetuneOffsets = [7]float64{
	-0.11002313,
	-0.06288439,
	-0.01952356,
	0.0,
	0.01991221,
	0.06216538,
	0.10745242,
}

// Incommensurate initial phase offsets prevent comb cancellation at note start
var initPhases = [7]float64{
	0.00,
	0.37,
	0.71,
	0.13,
	0.59,
	0.83,
	0.41,
}

type BiquadHPF struct {
	b0, b1, b2 float64
	a1, a2     float64
	z1, z2     float64
}

func (f *BiquadHPF) Reset() {
	f.z1 = 0
	f.z2 = 0
}

func (f *BiquadHPF) SetCutoff(cutoffHz, sampleRate float64) {
	fc := cutoffHz
	if fc < 15.0 {
		fc = 15.0
	} else if fc > sampleRate*0.42 {
		fc = sampleRate * 0.42
	}
	w0 := 2.0 * math.Pi * fc / sampleRate
	cosW0 := math.Cos(w0)
	sinW0 := math.Sin(w0)
	alpha := sinW0 / (2.0 * 0.70710678) // Butterworth Q = 1/sqrt(2)
	a0 := 1.0 + alpha
	invA0 := 1.0 / a0

	f.b0 = ((1.0 + cosW0) * 0.5) * invA0
	f.b1 = -(1.0 + cosW0) * invA0
	f.b2 = f.b0
	f.a1 = (-2.0 * cosW0) * invA0
	f.a2 = (1.0 - alpha) * invA0
}

func (f *BiquadHPF) Process(x float64) float64 {
	y := f.b0*x + f.z1
	f.z1 = f.b1*x - f.a1*y + f.z2
	f.z2 = f.b2*x - f.a2*y
	return y
}

type LadderLPF struct {
	stage [4]float64
}

func (l *LadderLPF) Reset() {
	for i := 0; i < 4; i++ {
		l.stage[i] = 0
	}
}

func (l *LadderLPF) Process(x, cutoffHz, resonance, sampleRate float64) float64 {
	fc := cutoffHz
	if fc < 40.0 {
		fc = 40.0
	} else if fc > sampleRate*0.40 {
		fc = sampleRate * 0.40
	}
	g := math.Tan(math.Pi * fc / sampleRate)
	g = g / (1.0 + g)
	k := resonance * 3.6
	if k > 3.8 {
		k = 3.8
	}
	// Feedback from 4th stage with soft saturation
	fb := math.Tanh(x - k*l.stage[3])
	v := fb
	for i := 0; i < 4; i++ {
		l.stage[i] += g * (v - l.stage[i])
		v = l.stage[i]
	}
	return v
}

type SupersawEngine struct {
	sampleRate float64
	phases     [7]float64
	incs       [7]float64
	centerGain float64
	sideGain   float64
	hpf        BiquadHPF
	lpf        LadderLPF
}

func (e *SupersawEngine) Init(sr float64) {
	e.sampleRate = sr
	for i := 0; i < 7; i++ {
		e.phases[i] = initPhases[i]
		e.incs[i] = 220.0 / sr
	}
	e.centerGain = 0.7
	e.sideGain = 0.3
	e.hpf.Reset()
	e.lpf.Reset()
	e.SetParams(220.0, 0.5, 0.65)
}

func (e *SupersawEngine) SetParams(baseHz, detuneAmount, mixAmount float64) {
	d := detuneAmount
	if d < 0.0 {
		d = 0.0
	} else if d > 1.0 {
		d = 1.0
	}
	m := mixAmount
	if m < 0.0 {
		m = 0.0
	} else if m > 1.0 {
		m = 1.0
	}

	// Szabo JP-8000 detune curve approximation (steep rise near top of knob)
	detuneScale := 0.05*d + 0.35*d*d + 0.60*d*d*d*d

	for i := 0; i < 7; i++ {
		freq := baseHz * (1.0 + jpDetuneOffsets[i]*detuneScale)
		if freq < 5.0 {
			freq = 5.0
		} else if freq > e.sampleRate*0.46 {
			freq = e.sampleRate * 0.46
		}
		e.incs[i] = freq / e.sampleRate
	}

	// JP-8000 center vs side oscillator mix law
	e.centerGain = -0.55366*m + 0.99785
	e.sideGain = -0.73764*m*m + 1.2841*m + 0.044372

	// Pitch-tracking HPF sits just below fundamental to clean sub-oscillator beat mud
	e.hpf.SetCutoff(baseHz*0.92, e.sampleRate)
}

func polyblep64(t, dt float64) float64 {
	if t < dt {
		u := t / dt
		return u + u - u*u - 1.0
	} else if t > 1.0-dt {
		u := (t - 1.0) / dt
		return u*u + u + u + 1.0
	}
	return 0.0
}

func (e *SupersawEngine) NextSample(lpfCutoffHz, lpfResonance float64) float64 {
	var sideSum float64
	var centerVal float64

	for i := 0; i < 7; i++ {
		p := e.phases[i]
		dt := e.incs[i]
		saw := (2.0*p - 1.0) - polyblep64(p, dt)
		if i == 3 {
			centerVal = saw
		} else {
			sideSum += saw
		}
		p += dt
		if p >= 1.0 {
			p -= 1.0
		}
		e.phases[i] = p
	}

	// Normalize 6 side saws + center saw (equal-power unison gain)
	mixed := e.centerGain*centerVal + (e.sideGain*0.34)*sideSum
	hp := e.hpf.Process(mixed)
	lp := e.lpf.Process(hp, lpfCutoffHz, lpfResonance, e.sampleRate)
	return math.Tanh(lp * 0.95)
}
