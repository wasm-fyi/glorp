package main

import "math"

const (
	maxSamples    = 8192
	limiterLook   = 48
	rmsBlockSize  = 512
	rmsBlockHop   = 256
)

type AudioStats struct {
	SamplePeakLin float64
	TruePeakLin   float64
	TruePeakDb    float64
	GatedRmsDb    float64
	CrestFactorDb float64
}

type NormalizeConfig struct {
	TargetRmsDb      float64
	CeilingTruePeakDb float64
	MaxGainDb        float64
	EnableLimiter    bool
	ReleaseMs        float64
	SampleRate       float64
}

var (
	gEnvBuf      [maxSamples]float64
	gTpCoeffs    [3][8]float64
	gTpInitDone  bool
)

func initTruePeakFilter() {
	if gTpInitDone {
		return
	}
	// 4x oversampling 8-tap Hann-windowed sinc polyphase FIR (ITU-R BS.1770 style)
	for p := 0; p < 3; p++ {
		t := float64(p+1) * 0.25
		var sum float64
		for k := 0; k < 8; k++ {
			offset := t - float64(k-3)
			var w float64
			if math.Abs(offset) < 1e-9 {
				w = 1.0
			} else {
				x := math.Pi * offset
				sinc := math.Sin(x) / x
				hann := 0.5 * (1.0 + math.Cos(math.Pi*offset/4.0))
				w = sinc * hann
			}
			gTpCoeffs[p][k] = w
			sum += w
		}
		for k := 0; k < 8; k++ {
			gTpCoeffs[p][k] /= sum
		}
	}
	gTpInitDone = true
}

func dbToLin(db float64) float64 {
	return math.Pow(10.0, db/20.0)
}

func linToDb(lin float64) float64 {
	if lin < 1e-12 {
		return -240.0
	}
	return 20.0 * math.Log10(lin)
}

// truePeak4x evaluates 4x oversampled polyphase sinc interpolation around sample i
// to detect inter-sample overs.
func truePeak4x(buf []float64, i int) float64 {
	n := len(buf)
	peak := math.Abs(buf[i])
	if i < 3 || i+4 >= n {
		return peak
	}
	for p := 0; p < 3; p++ {
		var acc float64
		for k := 0; k < 8; k++ {
			acc += buf[i+k-3] * gTpCoeffs[p][k]
		}
		if a := math.Abs(acc); a > peak {
			peak = a
		}
	}
	return peak
}

// Pass 1: Scan stereo audio to compute sample peak, 4x true peak, and -70 dBFS gated integrated RMS.
func analyzeStereo(left, right []float64) AudioStats {
	initTruePeakFilter()
	n := len(left)
	if len(right) < n {
		n = len(right)
	}

	var samplePeak float64
	var truePeak float64
	for i := 0; i < n; i++ {
		al := math.Abs(left[i])
		ar := math.Abs(right[i])
		if al > samplePeak {
			samplePeak = al
		}
		if ar > samplePeak {
			samplePeak = ar
		}
		tpL := truePeak4x(left[:n], i)
		tpR := truePeak4x(right[:n], i)
		if tpL > truePeak {
			truePeak = tpL
		}
		if tpR > truePeak {
			truePeak = tpR
		}
	}
	if samplePeak > truePeak {
		truePeak = samplePeak
	}

	// Gated integrated RMS over overlapping 512-sample blocks (threshold -70 dBFS = 1e-7 power)
	const gatePowerThresh = 1e-7
	var gatedPowerSum float64
	var gatedBlocks int
	var ungatedPowerSum float64
	var totalBlocks int

	for start := 0; start+rmsBlockSize <= n; start += rmsBlockHop {
		var blkSum float64
		for j := 0; j < rmsBlockSize; j++ {
			l := left[start+j]
			r := right[start+j]
			blkSum += 0.5 * (l*l + r*r)
		}
		meanPow := blkSum / float64(rmsBlockSize)
		ungatedPowerSum += meanPow
		totalBlocks++
		if meanPow > gatePowerThresh {
			gatedPowerSum += meanPow
			gatedBlocks++
		}
	}

	var rmsLin float64
	if gatedBlocks > 0 {
		rmsLin = math.Sqrt(gatedPowerSum / float64(gatedBlocks))
	} else if totalBlocks > 0 {
		rmsLin = math.Sqrt(ungatedPowerSum / float64(totalBlocks))
	}

	tpDb := linToDb(truePeak)
	rmsDb := linToDb(rmsLin)
	return AudioStats{
		SamplePeakLin: samplePeak,
		TruePeakLin:   truePeak,
		TruePeakDb:    tpDb,
		GatedRmsDb:    rmsDb,
		CrestFactorDb: tpDb - rmsDb,
	}
}

// Pass 2: Apply optimal headroom-safe gain + optional lookahead true-peak limiter stage.
func normalizeStereo(left, right []float64, stats AudioStats, cfg NormalizeConfig) (float64, AudioStats) {
	n := len(left)
	if len(right) < n {
		n = len(right)
	}
	if n > maxSamples {
		n = maxSamples
	}

	gainDb := cfg.TargetRmsDb - stats.GatedRmsDb
	if gainDb > cfg.MaxGainDb {
		gainDb = cfg.MaxGainDb
	}
	headroomMaxGainDb := cfg.CeilingTruePeakDb - stats.TruePeakDb
	if !cfg.EnableLimiter && gainDb > headroomMaxGainDb {
		gainDb = headroomMaxGainDb
	}

	gainLin := dbToLin(gainDb)
	ceilingLin := dbToLin(cfg.CeilingTruePeakDb)

	if !cfg.EnableLimiter {
		for i := 0; i < n; i++ {
			left[i] *= gainLin
			right[i] *= gainLin
		}
		return gainDb, analyzeStereo(left[:n], right[:n])
	}

	// Build lookahead peak requirement envelope over the gained signal
	for i := 0; i < n; i++ {
		left[i] *= gainLin
		right[i] *= gainLin
	}
	for i := 0; i < n; i++ {
		req := truePeak4x(left[:n], i)
		if tpR := truePeak4x(right[:n], i); tpR > req {
			req = tpR
		}
		gEnvBuf[i] = req
	}

	// Lookahead max + smooth release gain reduction
	relSamples := (cfg.ReleaseMs * 0.001) * cfg.SampleRate
	relCoeff := 0.995
	if relSamples > 1.0 {
		relCoeff = math.Exp(-1.0 / relSamples)
	}

	curGain := 1.0
	for i := 0; i < n; i++ {
		winEnd := i + limiterLook
		if winEnd > n {
			winEnd = n
		}
		futurePeak := ceilingLin
		for k := i; k < winEnd; k++ {
			if gEnvBuf[k] > futurePeak {
				futurePeak = gEnvBuf[k]
			}
		}
		neededGain := 1.0
		if futurePeak > ceilingLin {
			neededGain = ceilingLin / futurePeak
		}
		if neededGain < curGain {
			// Fast attack across lookahead window
			curGain += (neededGain - curGain) * 0.35
			if curGain < neededGain {
				curGain = neededGain
			}
		} else {
			curGain = relCoeff*curGain + (1.0-relCoeff)*neededGain
		}
		if curGain > 1.0 {
			curGain = 1.0
		}

		left[i] *= curGain
		right[i] *= curGain
	}

	return gainDb, analyzeStereo(left[:n], right[:n])
}
