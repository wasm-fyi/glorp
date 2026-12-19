package main

import "math"

const (
	firTaps     = 128
	firHalfTaps = firTaps / 2 // 64 symmetric pairs
	gridSize    = 512
	remezOrder  = firHalfTaps // 64 cosine terms for Type-II 128-tap filter
	maxExtrema  = remezOrder + 1
)

// RemezDesign holds scratch arrays for the Parks-McClellan equiripple solver
// (kept static so zero heap allocation occurs during benchmark()).
type RemezScratch struct {
	gridFreq [gridSize]float64
	gridDes  [gridSize]float64
	gridWt   [gridSize]float64
	gridErr  [gridSize]float64
	extIdx   [maxExtrema]int
	nextExt  [maxExtrema]int
	x        [maxExtrema]float64
	ad       [maxExtrema]float64
	y        [maxExtrema]float64
	hFull    [firTaps]float64
}

// DesignParksMcClellan128 computes a 128-tap Type-II linear-phase equiripple
// lowpass FIR filter via the Parks-McClellan (Remez exchange) algorithm,
// returning the folded 64-tap half-array `halfTaps`.
// Passband: [0, fp], Stopband: [fs, 0.5] (normalized frequency f in [0, 0.5]).
func DesignParksMcClellan128(
	fp float64,
	fs float64,
	wPass float64,
	wStop float64,
	s *RemezScratch,
	halfTaps *[firHalfTaps]float32,
) float64 {
	// 1. Construct dense frequency grid on [0, fp] U [fs, 0.495]
	// (Type-II symmetric even-length filters have a structural zero at f = 0.5)
	nPass := int(float64(gridSize) * (fp / (fp + (0.495 - fs))))
	if nPass < maxExtrema {
		nPass = maxExtrema
	}
	if nPass > gridSize-maxExtrema {
		nPass = gridSize - maxExtrema
	}
	nStop := gridSize - nPass

	for i := 0; i < nPass; i++ {
		f := fp * float64(i) / float64(nPass-1)
		q := math.Cos(math.Pi * f)
		s.gridFreq[i] = f
		s.gridDes[i] = 1.0 / q
		s.gridWt[i] = wPass * q
	}
	for i := 0; i < nStop; i++ {
		f := fs + (0.495-fs)*float64(i)/float64(nStop-1)
		q := math.Cos(math.Pi * f)
		idx := nPass + i
		s.gridFreq[idx] = f
		s.gridDes[idx] = 0.0
		s.gridWt[idx] = wStop * q
	}

	// 2. Initial extremal indices uniformly spaced across the grid
	r := remezOrder
	for i := 0; i <= r; i++ {
		s.extIdx[i] = (i * (gridSize - 1)) / r
	}

	// 3. Remez exchange iterations
	var delta float64
	for iter := 0; iter < 24; iter++ {
		for i := 0; i <= r; i++ {
			s.x[i] = math.Cos(2.0 * math.Pi * s.gridFreq[s.extIdx[i]])
		}

		// Barycentric Lagrange weights ad[i]
		for i := 0; i <= r; i++ {
			denom := 1.0
			xi := s.x[i]
			for j := 0; j <= r; j++ {
				if j != i {
					diff := xi - s.x[j]
					if math.Abs(diff) < 1e-12 {
						diff = 1e-12
					}
					denom *= diff
				}
			}
			s.ad[i] = 1.0 / denom
		}

		// Compute equiripple deviation delta
		num := 0.0
		den := 0.0
		sign := 1.0
		for i := 0; i <= r; i++ {
			idx := s.extIdx[i]
			num += s.ad[i] * s.gridDes[idx]
			den += sign * s.ad[i] / s.gridWt[idx]
			sign = -sign
		}
		if math.Abs(den) < 1e-18 {
			break
		}
		delta = num / den

		// Target amplitude at extremal nodes
		sign = 1.0
		for i := 0; i <= r; i++ {
			idx := s.extIdx[i]
			s.y[i] = s.gridDes[idx] - sign*delta/s.gridWt[idx]
			sign = -sign
		}

		// Evaluate weighted error across dense grid via barycentric interpolation
		for g := 0; g < gridSize; g++ {
			xg := math.Cos(2.0 * math.Pi * s.gridFreq[g])
			exact := -1
			for i := 0; i <= r; i++ {
				if math.Abs(xg-s.x[i]) < 1e-12 {
					exact = i
					break
				}
			}
			var aVal float64
			if exact >= 0 {
				aVal = s.y[exact]
			} else {
				p := 0.0
				q := 0.0
				for i := 0; i <= r; i++ {
					w := s.ad[i] / (xg - s.x[i])
					p += w * s.y[i]
					q += w
				}
				aVal = p / q
			}
			s.gridErr[g] = s.gridWt[g] * (s.gridDes[g] - aVal)
		}

		// Find local extrema on the grid
		found := 0
		for g := 0; g < gridSize && found < maxExtrema; g++ {
			absC := math.Abs(s.gridErr[g])
			isPeak := false
			if g == 0 {
				if absC >= math.Abs(s.gridErr[1]) {
					isPeak = true
				}
			} else if g == gridSize-1 {
				if absC >= math.Abs(s.gridErr[gridSize-2]) {
					isPeak = true
				}
			} else {
				if absC >= math.Abs(s.gridErr[g-1]) && absC >= math.Abs(s.gridErr[g+1]) {
					isPeak = true
				}
			}
			if isPeak {
				if found == 0 || (s.gridErr[g]*s.gridErr[s.nextExt[found-1]] < 0) {
					s.nextExt[found] = g
					found++
				} else if absC > math.Abs(s.gridErr[s.nextExt[found-1]]) {
					s.nextExt[found-1] = g
				}
			}
		}

		if found < maxExtrema {
			break
		}

		changed := false
		for i := 0; i <= r; i++ {
			if s.extIdx[i] != s.nextExt[i] {
				changed = true
			}
			s.extIdx[i] = s.nextExt[i]
		}
		if !changed {
			break
		}
	}

	// 4. Reconstruct Type-II 128-tap symmetric impulse response via frequency sampling IDFT
	// Evaluate A(f) * cos(pi*f) at f_k = k / 128 for k = 0..63
	var freqResp [firHalfTaps]float64
	for k := 0; k < firHalfTaps; k++ {
		f := float64(k) / float64(firTaps)
		xk := math.Cos(2.0 * math.Pi * f)
		exact := -1
		for i := 0; i <= r; i++ {
			if math.Abs(xk-s.x[i]) < 1e-12 {
				exact = i
				break
			}
		}
		var aVal float64
		if exact >= 0 {
			aVal = s.y[exact]
		} else {
			p := 0.0
			q := 0.0
			for i := 0; i <= r; i++ {
				w := s.ad[i] / (xk - s.x[i])
				p += w * s.y[i]
				q += w
			}
			aVal = p / q
		}
		if f > fp && f < fs {
			// Smooth transition interpolation if needed; outside grid clamp cleanly
			t := (f - fp) / (fs - fp)
			aVal = (1.0 - t)
		}
		freqResp[k] = aVal * math.Cos(math.Pi*f)
	}

	// Inverse symmetric Type-II cosine transform to obtain h[0..63]
	for n := 0; n < firHalfTaps; n++ {
		sum := freqResp[0]
		angleBase := 2.0 * math.Pi * (float64(n) - 0.5*float64(firTaps-1)) / float64(firTaps)
		for k := 1; k < firHalfTaps; k++ {
			sum += 2.0 * freqResp[k] * math.Cos(angleBase*float64(k))
		}
		val := sum / float64(firTaps)
		s.hFull[n] = val
		s.hFull[firTaps-1-n] = val
		halfTaps[n] = float32(val)
	}

	return math.Abs(delta)
}
