package main

import (
	"encoding/binary"
	"math"
)

const (
	sampleRate  = 48000.0
	blockFrames = 64
	numBlocks   = 64
)

var (
	gEngine SupersawEngine
	gBlock  [blockFrames]float64
	gHashBuf [8]byte
)

func fnv1aU64(h, v uint64) uint64 {
	binary.LittleEndian.PutUint64(gHashBuf[:], v)
	for i := 0; i < 8; i++ {
		h ^= uint64(gHashBuf[i])
		h *= 1099511628211
	}
	return h
}

func quantizeQ24(x float64) int32 {
	if x < -1.99 {
		x = -1.99
	} else if x > 1.99 {
		x = 1.99
	}
	return int32(x * 8388608.0)
}

func verifyKAT(h uint64) (uint64, uint64) {
	// 1. Zero detune & zero side mix collapses to pure center oscillator
	gEngine.Init(sampleRate)
	gEngine.SetParams(440.0, 0.0, 0.0)
	var peak0, sumSq0 float64
	for i := 0; i < 512; i++ {
		s := gEngine.NextSample(16000.0, 0.1)
		sumSq0 += s * s
		if math.Abs(s) > peak0 {
			peak0 = math.Abs(s)
		}
	}
	if peak0 < 0.25 || sumSq0 < 10.0 {
		return 1, 0
	}

	// 2. Full detune & high mix should stay bounded and energetic
	gEngine.Init(sampleRate)
	gEngine.SetParams(440.0, 0.85, 0.80)
	var peak1, sumSq1 float64
	for i := 0; i < 512; i++ {
		s := gEngine.NextSample(16000.0, 0.2)
		sumSq1 += s * s
		if math.Abs(s) > peak1 {
			peak1 = math.Abs(s)
		}
	}
	if peak1 > 1.05 || sumSq1 < 4.0 {
		return 2, 0
	}

	// 3. Tracking HPF removes DC offset after initial transient settles
	var sumMean float64
	gEngine.Init(sampleRate)
	gEngine.SetParams(440.0, 0.9, 0.9)
	for i := 0; i < 1024; i++ {
		s := gEngine.NextSample(18000.0, 0.0)
		if i >= 512 {
			sumMean += s
		}
	}
	if math.Abs(sumMean/512.0) > 0.06 {
		return 3, 0
	}

	h = fnv1aU64(h, uint64(uint32(quantizeQ24(sumSq0*0.01))))
	h = fnv1aU64(h, uint64(uint32(quantizeQ24(sumSq1*0.01))))
	return 0, h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	h := uint64(14695981039346656037)
	errCode, hKat := verifyKAT(h)
	if errCode != 0 {
		return 0xDEADBEEFCAFE0000 + errCode
	}
	h = hKat

	// Classic trance chord / unison lead progression
	midiNotes := [4]float64{45.0, 52.0, 57.0, 64.0}
	gEngine.Init(sampleRate)

	for blk := 0; blk < numBlocks; blk++ {
		noteIdx := (blk / 16) & 3
		baseHz := 440.0 * math.Pow(2.0, (midiNotes[noteIdx]-69.0)/12.0)

		progress := float64(blk) / float64(numBlocks-1)
		detune := 0.20 + 0.72*math.Sin(math.Pi*progress)
		mix := 0.35 + 0.55*progress
		gEngine.SetParams(baseHz, detune, mix)

		// Sweeping subtractive ladder filter cutoff & resonance
		cutoff := 450.0 + 7200.0*(0.5-0.5*math.Cos(2.0*math.Pi*progress*2.0))
		resonance := 0.25 + 0.45*math.Sin(math.Pi*progress)

		var blkEnergy float64
		for i := 0; i < blockFrames; i++ {
			s := gEngine.NextSample(cutoff, resonance)
			gBlock[i] = s
			blkEnergy += s * s
			h = fnv1aU64(h, uint64(uint32(quantizeQ24(s))))
		}
		h = fnv1aU64(h, uint64(uint32(quantizeQ24(blkEnergy*0.01))))
	}

	return h
}

func main() {}
