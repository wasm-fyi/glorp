package main

// FarrowResampler4 implements a 4-channel 3rd-order Lagrange continuous fractional
// resampler using the Farrow polynomial decomposition and nested Horner evaluation.
//
// For 4-point history [x0, x1, x2, x3] (x0 = oldest, x3 = newest) and fractional offset
// mu in [0, 1) between x1 and x2:
//   c0 = x1
//   c1 = (-1/3)*x0 - (1/2)*x1 + x2 - (1/6)*x3
//   c2 = (1/2)*x0 - x1 + (1/2)*x2
//   c3 = (-1/6)*x0 + (1/2)*x1 - (1/2)*x2 + (1/6)*x3
//   y(mu) = ((c3 * mu + c2) * mu + c1) * mu + c0
type FarrowResampler4 struct {
	hist [4][4]float32 // 4-sample history per channel, [tap][channel] for 4-wide SIMD
	mu   float64
}

func (f *FarrowResampler4) Reset() {
	for t := 0; t < 4; t++ {
		for ch := 0; ch < 4; ch++ {
			f.hist[t][ch] = 0
		}
	}
	f.mu = 0.0
}

func (f *FarrowResampler4) PushSample(s [4]float32) {
	// Shift 4-sample history window
	f.hist[0] = f.hist[1]
	f.hist[1] = f.hist[2]
	f.hist[2] = f.hist[3]
	f.hist[3] = s
}

func (f *FarrowResampler4) Eval(mu float32) [4]float32 {
	const (
		oneHalf  float32 = 0.5
		oneThird float32 = 1.0 / 3.0
		oneSixth float32 = 1.0 / 6.0
	)
	var out [4]float32
	for ch := 0; ch < 4; ch++ {
		x0 := f.hist[0][ch]
		x1 := f.hist[1][ch]
		x2 := f.hist[2][ch]
		x3 := f.hist[3][ch]

		c0 := x1
		c1 := -oneThird*x0 - oneHalf*x1 + x2 - oneSixth*x3
		c2 := oneHalf*x0 - x1 + oneHalf*x2
		c3 := -oneSixth*x0 + oneHalf*x1 - oneHalf*x2 + oneSixth*x3

		out[ch] = ((c3*mu+c2)*mu+c1)*mu + c0
	}
	return out
}

// ResampleVariable consumes `in` frames (`[N][4]float32`) with a smoothly varying
// instantaneous ratio (baseRatio +/- modDepth * sin), writing `outFrames` frames to `out`.
func (f *FarrowResampler4) ResampleVariable(
	in [][4]float32,
	out [][4]float32,
	baseRatio float64,
	modDepth float64,
) int {
	inIdx := 0
	outIdx := 0

	// Prime the 4-sample history
	for i := 0; i < 4 && inIdx < len(in); i++ {
		f.PushSample(in[inIdx])
		inIdx++
	}

	for outIdx < len(out) && inIdx < len(in) {
		out[outIdx] = f.Eval(float32(f.mu))
		outIdx++

		// Smooth sinusoidal varispeed modulation around baseRatio
		// Cheap parabolic quarter-wave approximation via phase accumulator
		phase := float64(outIdx) * 0.0045
		// Triangle LFO in [-1, 1] for deterministic ratio sweep
		cyc := phase - float64(int(phase))
		var lfo float64
		if cyc < 0.5 {
			lfo = 4.0*cyc - 1.0
		} else {
			lfo = 3.0 - 4.0*cyc
		}
		ratio := baseRatio + modDepth*lfo
		if ratio < 0.35 {
			ratio = 0.35
		}
		f.mu += ratio
		for f.mu >= 1.0 && inIdx < len(in) {
			f.PushSample(in[inIdx])
			inIdx++
			f.mu -= 1.0
		}
	}
	return outIdx
}
