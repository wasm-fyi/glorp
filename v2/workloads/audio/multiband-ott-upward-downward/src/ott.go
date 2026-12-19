package main

import "math"

// BandParams configures an upward/downward OTT dynamics band.
type BandParams struct {
	InGainDB     float64
	OutGainDB    float64
	DownThreshDB float64
	DownRatio    float64 // e.g. 4.0 means 4:1 downward compression above DownThreshDB
	UpThreshDB   float64
	UpRatio      float64 // e.g. 4.0 means 4:1 upward compression below UpThreshDB
	MaxUpBoostDB float64 // cap upward gain so silence isn't boosted infinitely
	KneeDB       float64
	AttackMs     float64
	ReleaseMs    float64
}

type BandCompressor struct {
	p          BandParams
	inGain     float64
	outGain    float64
	attCoeff   float64
	relCoeff   float64
	envSq      float64
	gainSmooth float64
}

func InitBandCompressor(bc *BandCompressor, sr float64, p BandParams) {
	bc.p = p
	bc.inGain = dbToLin(p.InGainDB)
	bc.outGain = dbToLin(p.OutGainDB)
	bc.attCoeff = math.Exp(-1.0 / (sr * (p.AttackMs * 0.001)))
	bc.relCoeff = math.Exp(-1.0 / (sr * (p.ReleaseMs * 0.001)))
	bc.envSq = 1e-12
	bc.gainSmooth = 1.0
}

func (bc *BandCompressor) Reset() {
	bc.envSq = 1e-12
	bc.gainSmooth = 1.0
}

func dbToLin(db float64) float64 {
	return math.Exp(db * (math.Ln10 / 20.0))
}

func linToDb(lin float64) float64 {
	if lin < 1e-12 {
		return -240.0
	}
	return 20.0 * math.Log(lin) / math.Ln10
}

// ComputeGainDB computes the dual-ratio OTT upward + downward gain curve in dB.
func (bc *BandCompressor) ComputeGainDB(levelDB float64) float64 {
	p := &bc.p
	halfKnee := 0.5 * p.KneeDB
	gainDB := 0.0

	// Downward compression above DownThreshDB
	if p.DownRatio > 1.0 {
		over := levelDB - p.DownThreshDB
		slope := 1.0 - (1.0 / p.DownRatio)
		if over >= halfKnee {
			gainDB -= slope * over
		} else if over > -halfKnee && p.KneeDB > 0.0 {
			x := over + halfKnee
			gainDB -= slope * (x * x) / (2.0 * p.KneeDB)
		}
	}

	// Upward compression below UpThreshDB (boosts low-level detail)
	if p.UpRatio > 1.0 && levelDB > -96.0 {
		under := p.UpThreshDB - levelDB
		slope := 1.0 - (1.0 / p.UpRatio)
		var boost float64
		if under >= halfKnee {
			boost = slope * under
		} else if under > -halfKnee && p.KneeDB > 0.0 {
			x := under + halfKnee
			boost = slope * (x * x) / (2.0 * p.KneeDB)
		}
		if boost > p.MaxUpBoostDB {
			boost = p.MaxUpBoostDB
		}
		gainDB += boost
	}

	return gainDB
}

func (bc *BandCompressor) ProcessStereo(l, r float64) (float64, float64) {
	xl := l * bc.inGain
	xr := r * bc.inGain

	// Stereo-linked RMS/peak hybrid energy
	energy := 0.5 * (xl*xl + xr*xr)
	if energy > bc.envSq {
		bc.envSq = bc.attCoeff*bc.envSq + (1.0-bc.attCoeff)*energy
	} else {
		bc.envSq = bc.relCoeff*bc.envSq + (1.0-bc.relCoeff)*energy
	}

	levelDB := 0.5 * linToDb(bc.envSq+1e-12)
	targetGain := dbToLin(bc.ComputeGainDB(levelDB)) * bc.outGain

	// Smooth gain transitions to eliminate zipper noise
	bc.gainSmooth = 0.85*bc.gainSmooth + 0.15*targetGain
	return xl * bc.gainSmooth, xr * bc.gainSmooth
}

// MultibandOTT combines the 3-band LR4 crossover with 3 stereo OTT compressors and wet/dry depth.
type MultibandOTT struct {
	xo    LR4Crossover3Band
	bands [3]BandCompressor
	depth float64
}

func InitMultibandOTT(ott *MultibandOTT, sr, depth float64) {
	InitLR4Crossover3Band(&ott.xo, sr, 88.3, 2500.0)
	ott.depth = depth
	// Low band: tight sub control + warm upward body
	InitBandCompressor(&ott.bands[0], sr, BandParams{
		InGainDB: 1.5, OutGainDB: 2.0,
		DownThreshDB: -18.0, DownRatio: 6.0,
		UpThreshDB: -36.0, UpRatio: 4.0, MaxUpBoostDB: 14.0,
		KneeDB: 4.0, AttackMs: 12.0, ReleaseMs: 110.0,
	})
	// Mid band: hyper-dense vocal/synth presence
	InitBandCompressor(&ott.bands[1], sr, BandParams{
		InGainDB: 2.0, OutGainDB: 2.5,
		DownThreshDB: -16.0, DownRatio: 5.0,
		UpThreshDB: -34.0, UpRatio: 4.5, MaxUpBoostDB: 16.0,
		KneeDB: 5.0, AttackMs: 6.0, ReleaseMs: 80.0,
	})
	// High band: air & transient OTT shimmer
	InitBandCompressor(&ott.bands[2], sr, BandParams{
		InGainDB: 2.5, OutGainDB: 3.0,
		DownThreshDB: -20.0, DownRatio: 8.0,
		UpThreshDB: -38.0, UpRatio: 5.0, MaxUpBoostDB: 18.0,
		KneeDB: 4.0, AttackMs: 2.5, ReleaseMs: 55.0,
	})
}

func (ott *MultibandOTT) Reset() {
	ott.xo.Reset()
	for i := range ott.bands {
		ott.bands[i].Reset()
	}
}

func softClip(x float64) float64 {
	if x > 1.5 {
		return 1.0
	}
	if x < -1.5 {
		return -1.0
	}
	return x - (x*x*x)/6.75
}

func (ott *MultibandOTT) ProcessBlock(inL, inR, outL, outR []float64) {
	dry := 1.0 - ott.depth
	wet := ott.depth
	for i := 0; i < len(inL); i++ {
		xl := inL[i]
		xr := inR[i]

		l0, m0, h0 := ott.xo.SplitSample(0, xl)
		l1, m1, h1 := ott.xo.SplitSample(1, xr)

		wl0, wl1 := ott.bands[0].ProcessStereo(l0, l1)
		wm0, wm1 := ott.bands[1].ProcessStereo(m0, m1)
		wh0, wh1 := ott.bands[2].ProcessStereo(h0, h1)

		sumL := wl0 + wm0 + wh0
		sumR := wl1 + wm1 + wh1

		outL[i] = softClip(dry*xl + wet*sumL)
		outR[i] = softClip(dry*xr + wet*sumR)
	}
}
