package main

import "math"

const (
	sampleRate = 48000.0
	twoPi      = 2.0 * math.Pi
)

var (
	gLeft  [maxSamples]float64
	gRight [maxSamples]float64
)

func fnvMix64(h, v uint64) uint64 {
	h ^= v
	h *= 0x100000001b3
	return h
}

func verifyNormalizer() bool {
	// 1. Inter-sample true-peak test: fs/4 sine sampled at 45 deg phases has sample peak 0.7071
	//    but true peak ~1.000!
	for i := 0; i < 1024; i++ {
		s := math.Sin(twoPi*0.25*float64(i) + math.Pi*0.25)
		gLeft[i] = s
		gRight[i] = s
	}
	st := analyzeStereo(gLeft[:1024], gRight[:1024])
	if st.SamplePeakLin > 0.72 || st.TruePeakLin < 0.96 {
		return false
	}

	// 2. Peak-safe normalization of quiet sine (-26 dB) to -14 dB RMS without clipping -1 dBTP
	for i := 0; i < 2048; i++ {
		s := 0.05 * math.Sin(twoPi*440.0*float64(i)/sampleRate)
		gLeft[i] = s
		gRight[i] = s
	}
	st2 := analyzeStereo(gLeft[:2048], gRight[:2048])
	cfg := NormalizeConfig{
		TargetRmsDb:       -14.0,
		CeilingTruePeakDb: -1.0,
		MaxGainDb:         24.0,
		EnableLimiter:     false,
		ReleaseMs:         60.0,
		SampleRate:        sampleRate,
	}
	_, post := normalizeStereo(gLeft[:2048], gRight[:2048], st2, cfg)
	if post.TruePeakDb > -0.95 || math.Abs(post.GatedRmsDb-(-14.0)) > 0.25 {
		return false
	}

	return true
}

func fillStem(stemIdx int) {
	for i := 0; i < maxSamples; i++ {
		t := float64(i) / sampleRate
		var l, r float64
		switch stemIdx {
		case 0:
			// Quiet acoustic fingerpicking with sharp attack transients
			env := math.Exp(-float64(i%2048) / 600.0)
			l = 0.09 * env * (math.Sin(twoPi*220.0*t) + 0.5*math.Sin(twoPi*440.0*t))
			r = 0.08 * env * (math.Sin(twoPi*220.0*t+0.2) + 0.5*math.Sin(twoPi*660.0*t))
		case 1:
			// Dynamic orchestral swell
			swell := 0.08 + 0.35*math.Sin(math.Pi*float64(i)/float64(maxSamples))
			l = swell * (0.6*math.Sin(twoPi*146.83*t) + 0.4*math.Sin(twoPi*293.66*t))
			r = swell * (0.6*math.Sin(twoPi*146.83*t+0.4) + 0.4*math.Sin(twoPi*440.0*t))
		case 2:
			// Punchy drum loop with hot transient spikes
			hit := 0.15
			if (i % 2048) < 96 {
				hit = 0.92
			}
			l = hit * math.Sin(twoPi*90.0*t)
			r = hit * math.Sin(twoPi*90.0*t+0.15)
		default:
			// Spoken word with silent pauses (tests RMS silence gating)
			active := 0.0
			if (i%2048) >= 300 && (i%2048) < 1400 {
				active = 1.0
			}
			l = active * 0.22 * (math.Sin(twoPi*180.0*t) + 0.4*math.Sin(twoPi*540.0*t))
			r = l * 0.95
		}
		gLeft[i] = l
		gRight[i] = r
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyNormalizer() {
		return 0xDEAD000800000001
	}

	configs := [2]NormalizeConfig{
		{
			TargetRmsDb:       -16.0,
			CeilingTruePeakDb: -1.0,
			MaxGainDb:         24.0,
			EnableLimiter:     false,
			ReleaseMs:         80.0,
			SampleRate:        sampleRate,
		},
		{
			TargetRmsDb:       -12.0,
			CeilingTruePeakDb: -1.0,
			MaxGainDb:         24.0,
			EnableLimiter:     true,
			ReleaseMs:         50.0,
			SampleRate:        sampleRate,
		},
	}

	var checksum uint64 = 0xcbf29ce484222325
	for pass := 0; pass < 2; pass++ {
		cfg := configs[pass]
		for stem := 0; stem < 4; stem++ {
			fillStem(stem)
			pre := analyzeStereo(gLeft[:], gRight[:])
			appliedDb, post := normalizeStereo(gLeft[:], gRight[:], pre, cfg)

			if post.TruePeakDb > cfg.CeilingTruePeakDb+0.15 {
				return 0xDEAD000800000002
			}

			checksum = fnvMix64(checksum, uint64(int64(math.Round(pre.GatedRmsDb*1000.0))))
			checksum = fnvMix64(checksum, uint64(int64(math.Round(appliedDb*1000.0))))
			checksum = fnvMix64(checksum, uint64(int64(math.Round(post.TruePeakDb*1000.0))))
			checksum = fnvMix64(checksum, uint64(int64(math.Round(post.GatedRmsDb*1000.0))))

			for i := 0; i < maxSamples; i += 4 {
				ql := uint64(uint32(int32(gLeft[i] * 8388607.0)))
				qr := uint64(uint32(int32(gRight[i] * 8388607.0)))
				checksum = fnvMix64(checksum, ql^(qr<<32))
			}
		}
	}

	return checksum
}
