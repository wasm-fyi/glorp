package main

import "math"

// Biquad implements a Transposed Direct Form II second-order IIR section.
type Biquad struct {
	b0, b1, b2 float64
	a1, a2     float64
	z1, z2     float64
}

func (b *Biquad) Reset() {
	b.z1 = 0
	b.z2 = 0
}

func (b *Biquad) Step(x float64) float64 {
	y := b.b0*x + b.z1
	b.z1 = b.b1*x - b.a1*y + b.z2
	b.z2 = b.b2*x - b.a2*y
	return y
}

func makeButterworthLP(sr, fc float64) Biquad {
	w0 := 2.0 * math.Pi * fc / sr
	c := math.Cos(w0)
	s := math.Sin(w0)
	alpha := s / math.Sqrt2
	a0Inv := 1.0 / (1.0 + alpha)
	b1 := (1.0 - c) * a0Inv
	b0 := b1 * 0.5
	return Biquad{
		b0: b0, b1: b1, b2: b0,
		a1: (-2.0 * c) * a0Inv,
		a2: (1.0 - alpha) * a0Inv,
	}
}

func makeButterworthHP(sr, fc float64) Biquad {
	w0 := 2.0 * math.Pi * fc / sr
	c := math.Cos(w0)
	s := math.Sin(w0)
	alpha := s / math.Sqrt2
	a0Inv := 1.0 / (1.0 + alpha)
	b1 := -(1.0 + c) * a0Inv
	b0 := -b1 * 0.5
	return Biquad{
		b0: b0, b1: b1, b2: b0,
		a1: (-2.0 * c) * a0Inv,
		a2: (1.0 - alpha) * a0Inv,
	}
}

// makeAllpass2 matches the phase response of a 2nd-order LR4 crossover split at fc.
func makeAllpass2(sr, fc float64) Biquad {
	w0 := 2.0 * math.Pi * fc / sr
	c := math.Cos(w0)
	s := math.Sin(w0)
	alpha := s / math.Sqrt2
	a0Inv := 1.0 / (1.0 + alpha)
	return Biquad{
		b0: (1.0 - alpha) * a0Inv,
		b1: (-2.0 * c) * a0Inv,
		b2: (1.0 + alpha) * a0Inv,
		a1: (-2.0 * c) * a0Inv,
		a2: (1.0 - alpha) * a0Inv,
	}
}

// LR4Crossover3Band splits stereo audio into Low, Mid, and High bands with phase-aligned allpass compensation.
type LR4Crossover3Band struct {
	lpLow  [2][2]Biquad // [channel][stage]
	hpLow  [2][2]Biquad
	lpHigh [2][2]Biquad
	hpHigh [2][2]Biquad
	apLow  [2]Biquad
}

func InitLR4Crossover3Band(xo *LR4Crossover3Band, sr, fLow, fHigh float64) {
	lpL := makeButterworthLP(sr, fLow)
	hpL := makeButterworthHP(sr, fLow)
	lpH := makeButterworthLP(sr, fHigh)
	hpH := makeButterworthHP(sr, fHigh)
	ap := makeAllpass2(sr, fHigh)
	for ch := 0; ch < 2; ch++ {
		xo.lpLow[ch][0] = lpL
		xo.lpLow[ch][1] = lpL
		xo.hpLow[ch][0] = hpL
		xo.hpLow[ch][1] = hpL
		xo.lpHigh[ch][0] = lpH
		xo.lpHigh[ch][1] = lpH
		xo.hpHigh[ch][0] = hpH
		xo.hpHigh[ch][1] = hpH
		xo.apLow[ch] = ap
	}
}

func (xo *LR4Crossover3Band) Reset() {
	for ch := 0; ch < 2; ch++ {
		for st := 0; st < 2; st++ {
			xo.lpLow[ch][st].Reset()
			xo.hpLow[ch][st].Reset()
			xo.lpHigh[ch][st].Reset()
			xo.hpHigh[ch][st].Reset()
		}
		xo.apLow[ch].Reset()
	}
}

func (xo *LR4Crossover3Band) SplitSample(ch int, x float64) (low, mid, high float64) {
	l1 := xo.lpLow[ch][0].Step(x)
	l2 := xo.lpLow[ch][1].Step(l1)
	low = xo.apLow[ch].Step(l2)

	mh1 := xo.hpLow[ch][0].Step(x)
	mh2 := xo.hpLow[ch][1].Step(mh1)

	m1 := xo.lpHigh[ch][0].Step(mh2)
	mid = xo.lpHigh[ch][1].Step(m1)

	h1 := xo.hpHigh[ch][0].Step(mh2)
	high = xo.hpHigh[ch][1].Step(h1)
	return
}
