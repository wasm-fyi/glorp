package main

import "math"

// DCBlockerChannel implements a first-order pole-zero DC offset blocker:
//
//	H(z) = (1 - z^-1) / (1 - R * z^-1)
//
// with optional gain normalization g = (1 + R) / 2 for unity Nyquist gain.
type DCBlockerChannel struct {
	xPrev float64
	yPrev float64
	poleR float64
	gain  float64
}

func NewDCBlockerChannel(poleR float64, normalize bool) DCBlockerChannel {
	g := 1.0
	if normalize {
		g = 0.5 * (1.0 + poleR)
	}
	return DCBlockerChannel{
		poleR: poleR,
		gain:  g,
	}
}

func PoleFromCutoff(cutoffHz, sampleRate float64) float64 {
	// R ≈ 1 - 2*pi*fc/fs (clamped to stable open unit disk)
	r := 1.0 - (2.0*math.Pi*cutoffHz)/sampleRate
	if r < 0.85 {
		r = 0.85
	} else if r > 0.9999 {
		r = 0.9999
	}
	return r
}

func (c *DCBlockerChannel) Reset() {
	c.xPrev = 0
	c.yPrev = 0
}

func (c *DCBlockerChannel) Process(x float64) float64 {
	y := c.gain*(x-c.xPrev) + c.poleR*c.yPrev
	c.xPrev = x
	c.yPrev = y
	return y
}

// StereoDCBlocker maintains a 2-sample delay register (x[n-1], y[n-1]) per stereo channel.
type StereoDCBlocker struct {
	Left  DCBlockerChannel
	Right DCBlockerChannel
}

func NewStereoDCBlocker(poleR float64, normalize bool) StereoDCBlocker {
	return StereoDCBlocker{
		Left:  NewDCBlockerChannel(poleR, normalize),
		Right: NewDCBlockerChannel(poleR, normalize),
	}
}

func (s *StereoDCBlocker) Reset() {
	s.Left.Reset()
	s.Right.Reset()
}

func (s *StereoDCBlocker) ProcessStereoBlock(left, right []float64) {
	n := len(left)
	if len(right) < n {
		n = len(right)
	}
	for i := 0; i < n; i++ {
		left[i] = s.Left.Process(left[i])
		right[i] = s.Right.Process(right[i])
	}
}
