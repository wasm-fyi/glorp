package main

import (
	"encoding/binary"
	"math"
)

const (
	SampleRate = 48000.0
	BlockLen   = 4096
)

var (
	gInL  [BlockLen]float64
	gInR  [BlockLen]float64
	gOutL [BlockLen]float64
	gOutR [BlockLen]float64
	gPcm  [BlockLen * 2]int16
	gXO   LR4Crossover3Band
	gBC   BandCompressor
	gOTT  MultibandOTT
)

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func synthElectronicMaster(seed uint64) {
	rng := seed
	for i := 0; i < BlockLen; i++ {
		t := float64(i) / SampleRate
		// Punchy 55 Hz sub bass + dynamic kick envelope every 1024 samples
		kickPos := float64(i%1024) / 1024.0
		kickEnv := math.Exp(-6.0 * kickPos)
		sub := 0.55 * kickEnv * math.Sin(2.0*math.Pi*(52.0+90.0*math.Exp(-24.0*kickPos))*t)

		// Stereo supersaw chord in mid/high range with dynamic swells
		swell := 0.15 + 0.85*(0.5-0.5*math.Cos(2.0*math.Pi*float64(i)/float64(BlockLen)))
		midL := swell * (0.20*math.Sin(2.0*math.Pi*220.0*t) + 0.15*math.Sin(2.0*math.Pi*330.0*t+0.3))
		midR := swell * (0.20*math.Sin(2.0*math.Pi*221.2*t) + 0.15*math.Sin(2.0*math.Pi*328.8*t-0.3))

		// Quiet high-frequency air / hi-hat shimmer to exercise upward compression
		rng ^= rng << 13
		rng ^= rng >> 7
		rng ^= rng << 17
		noise := (float64(int32(rng>>32)) / 2147483648.0) * 0.04
		hi := (0.06*math.Sin(2.0*math.Pi*6200.0*t) + noise) * (0.3 + 0.7*(1.0-kickPos))

		gInL[i] = sub + midL + hi
		gInR[i] = sub + midR - hi*0.8
	}
}

// verifyKAT checks LR4 crossover unity-magnitude summation and dual-ratio OTT gain curve invariants.
func verifyKAT() uint64 {
	InitLR4Crossover3Band(&gXO, SampleRate, 88.3, 2500.0)
	var inEnergy, sumEnergy float64
	for i := 0; i < 8192; i++ {
		t := float64(i) / SampleRate
		x := 0.4*math.Sin(2.0*math.Pi*60.0*t) +
			0.3*math.Sin(2.0*math.Pi*800.0*t) +
			0.2*math.Sin(2.0*math.Pi*6000.0*t)
		l, m, h := gXO.SplitSample(0, x)
		s := l + m + h
		if i >= 4096 {
			inEnergy += x * x
			sumEnergy += s * s
		}
	}
	ratio := sumEnergy / (inEnergy + 1e-12)
	if ratio < 0.97 || ratio > 1.03 {
		return 0xDEAD0001
	}

	// Verify downward compression attenuates loud signals and upward compression boosts quiet signals
	InitBandCompressor(&gBC, SampleRate, BandParams{
		DownThreshDB: -16.0, DownRatio: 4.0,
		UpThreshDB: -36.0, UpRatio: 4.0, MaxUpBoostDB: 15.0,
		KneeDB: 2.0, AttackMs: 5.0, ReleaseMs: 50.0,
	})
	gLoud := gBC.ComputeGainDB(-4.0)
	gMid := gBC.ComputeGainDB(-24.0)
	gQuiet := gBC.ComputeGainDB(-48.0)
	if !(gLoud < -4.0 && math.Abs(gMid) < 1e-6 && gQuiet > 4.0) {
		return 0xDEAD0002
	}
	return 0
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if err := verifyKAT(); err != 0 {
		return err
	}

	h := uint64(14695981039346656037)
	var bytes8 [8]byte

	depths := [3]float64{0.35, 0.70, 1.00}
	for pass := 0; pass < 3; pass++ {
		synthElectronicMaster(0x9e3779b97f4a7c15 ^ uint64(pass)*0x94d049bb133111eb)
		InitMultibandOTT(&gOTT, SampleRate, depths[pass])
		gOTT.ProcessBlock(gInL[:], gInR[:], gOutL[:], gOutR[:])

		// Quantize stereo PCM16 using sign-extending integer arithmetic & 4-sample batching
		for i := 0; i < BlockLen; i++ {
			sl := int32(gOutL[i] * 32767.0)
			sr := int32(gOutR[i] * 32767.0)
			if sl > 32767 {
				sl = 32767
			} else if sl < -32767 {
				sl = -32767
			}
			if sr > 32767 {
				sr = 32767
			} else if sr < -32767 {
				sr = -32767
			}
			gPcm[2*i] = int16(sl)
			gPcm[2*i+1] = int16(sr)
		}

		// Sign-extend int16 stereo pairs to int32 and pack into deterministic digest
		for i := 0; i+3 < BlockLen; i += 4 {
			acc := int32(gPcm[2*i]) ^ (int32(gPcm[2*i+1]) << 8) ^
				(int32(gPcm[2*i+2]) << 16) ^ (int32(gPcm[2*i+5]) << 1)
			binary.LittleEndian.PutUint64(bytes8[:], uint64(uint32(acc))|
				(uint64(uint16(gPcm[2*i+3]))<<32)|
				(uint64(uint16(gPcm[2*i+7]))<<48))
			h = fnv1a64(h, binary.LittleEndian.Uint64(bytes8[:]))
		}
	}

	return h
}

func main() {}
