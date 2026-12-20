package main

import "math"

type CWTStats struct {
	TotalEnergy     float64
	WaveletEntropy  float64
	Ridge1MeanFreq  float64
	Ridge2MeanFreq  float64
	Ridge1MeanPower float64
}

func (ws *CWTWorkspace) computeMorletCWT() {
	dt := 1.0 / SampleFs
	// Forward FFT of signal
	for i := 0; i < SigN; i++ {
		ws.SigFftRe[i] = ws.Signal[i]
		ws.SigFftIm[i] = 0.0
	}
	ws.fft(&ws.SigFftRe, &ws.SigFftIm, false)

	// Morlet wavelet parameters: s0 = 2 * dt, dj = 0.125 (8 voices per octave)
	s0 := 2.0 * dt
	dj := 0.125
	piQuarter := math.Pow(math.Pi, -0.25)
	admissCorr := math.Exp(-0.5 * Omega0 * Omega0)
	fourierFactor := (4.0 * math.Pi) / (Omega0 + math.Sqrt(2.0+Omega0*Omega0))

	dOmega := (2.0 * math.Pi) / (float64(SigN) * dt)

	for sIdx := 0; sIdx < NumScales; sIdx++ {
		scale := s0 * math.Pow(2.0, float64(sIdx)*dj)
		ws.Scales[sIdx] = scale
		ws.ScaleFreqs[sIdx] = 1.0 / (fourierFactor * scale)

		normFactor := math.Sqrt(2.0*math.Pi*scale/dt) * piQuarter

		// Multiply signal FFT by conjugate Morlet Fourier wavelet
		// Analytic wavelet vanishes for negative frequencies (k > SigN/2)
		ws.WorkRe[0] = 0.0
		ws.WorkIm[0] = 0.0
		for k := 1; k <= SigN/2; k++ {
			omega := float64(k) * dOmega
			sw := scale * omega
			d := sw - Omega0
			psiHat := normFactor * (math.Exp(-0.5*d*d) - admissCorr*math.Exp(-0.5*sw*sw))
			ws.WorkRe[k] = ws.SigFftRe[k] * psiHat
			ws.WorkIm[k] = ws.SigFftIm[k] * psiHat
		}
		for k := SigN/2 + 1; k < SigN; k++ {
			ws.WorkRe[k] = 0.0
			ws.WorkIm[k] = 0.0
		}

		ws.fft(&ws.WorkRe, &ws.WorkIm, true)

		for t := 0; t < SigN; t++ {
			re := ws.WorkRe[t]
			im := ws.WorkIm[t]
			ws.Scalogram[sIdx][t] = re*re + im*im
			ws.PhaseMap[sIdx][t] = math.Atan2(im, re)
		}
	}
}

func (ws *CWTWorkspace) extractRidgeDP(ridge *[SigN]int16, suppressOther bool, other *[SigN]int16) float64 {
	const maxJump = 4
	const jumpPenalty = 0.35

	for s := 0; s < NumScales; s++ {
		p := ws.Scalogram[s][0]
		if suppressOther {
			diff := s - int(other[0])
			if diff < 0 {
				diff = -diff
			}
			if diff <= 5 {
				p *= 1e-6
			}
		}
		ws.DpPrev[s] = math.Log(p + 1e-12)
		ws.DpBack[0][s] = int8(s)
	}

	for t := 1; t < SigN; t++ {
		for s := 0; s < NumScales; s++ {
			p := ws.Scalogram[s][t]
			if suppressOther {
				diff := s - int(other[t])
				if diff < 0 {
					diff = -diff
				}
				if diff <= 5 {
					p *= 1e-6
				}
			}
			logP := math.Log(p + 1e-12)

			bestVal := -1e30
			bestPrev := s
			lo := s - maxJump
			if lo < 0 {
				lo = 0
			}
			hi := s + maxJump
			if hi >= NumScales {
				hi = NumScales - 1
			}
			for prev := lo; prev <= hi; prev++ {
				ds := float64(s - prev)
				cand := ws.DpPrev[prev] - jumpPenalty*ds*ds
				if cand > bestVal {
					bestVal = cand
					bestPrev = prev
				}
			}
			ws.DpScore[s] = bestVal + logP
			ws.DpBack[t][s] = int8(bestPrev)
		}
		for s := 0; s < NumScales; s++ {
			ws.DpPrev[s] = ws.DpScore[s]
		}
	}

	bestS := 0
	bestFinal := ws.DpPrev[0]
	for s := 1; s < NumScales; s++ {
		if ws.DpPrev[s] > bestFinal {
			bestFinal = ws.DpPrev[s]
			bestS = s
		}
	}

	cur := bestS
	for t := SigN - 1; t >= 0; t-- {
		ridge[t] = int16(cur)
		cur = int(ws.DpBack[t][cur])
	}

	meanPower := 0.0
	for t := 0; t < SigN; t++ {
		meanPower += ws.Scalogram[ridge[t]][t]
	}
	return meanPower / float64(SigN)
}

func (ws *CWTWorkspace) computeStats(p1 float64) CWTStats {
	var st CWTStats
	st.Ridge1MeanPower = p1

	totalE := 0.0
	for s := 0; s < NumScales; s++ {
		for t := 0; t < SigN; t++ {
			totalE += ws.Scalogram[s][t]
		}
	}
	st.TotalEnergy = totalE

	entropy := 0.0
	if totalE > 0.0 {
		invE := 1.0 / totalE
		for s := 0; s < NumScales; s++ {
			for t := 0; t < SigN; t++ {
				prob := ws.Scalogram[s][t] * invE
				if prob > 1e-18 {
					entropy -= prob * math.Log(prob)
				}
			}
		}
	}
	st.WaveletEntropy = entropy

	f1Sum := 0.0
	f2Sum := 0.0
	for t := 0; t < SigN; t++ {
		f1Sum += ws.ScaleFreqs[ws.Ridge1[t]]
		f2Sum += ws.ScaleFreqs[ws.Ridge2[t]]
	}
	st.Ridge1MeanFreq = f1Sum / float64(SigN)
	st.Ridge2MeanFreq = f2Sum / float64(SigN)
	return st
}
