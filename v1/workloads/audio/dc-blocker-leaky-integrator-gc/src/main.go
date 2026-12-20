package main

import "math"

const (
	blockSize  = 512
	numBlocks  = 16
	sampleRate = 48000.0
)

var (
	bufL [blockSize]float64
	bufR [blockSize]float64
)

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func quantizeSample(v float64) uint64 {
	if v > 1.0 {
		v = 1.0
	} else if v < -1.0 {
		v = -1.0
	}
	q := int64(math.Round(v * 8388607.0))
	return uint64(q)
}

func verifyStepAndPassband() bool {
	// 1. Constant DC step of +0.75 must decay exponentially: 0.75 * 0.995^n
	ch := NewDCBlockerChannel(0.995, false)
	var last float64
	for i := 0; i < 4096; i++ {
		last = ch.Process(0.75)
	}
	if math.Abs(last) > 1e-8 {
		return false
	}

	// 2. High-frequency sine (2 kHz @ 48 kHz) must pass with near-unity RMS
	ch.Reset()
	chNorm := NewDCBlockerChannel(0.995, true)
	var sumSqIn, sumSqOut float64
	w := 2.0 * math.Pi * 2000.0 / sampleRate
	for i := 0; i < 2048; i++ {
		x := 0.5*math.Sin(w*float64(i)) + 0.42 // +0.42 DC offset
		y := chNorm.Process(x)
		if i >= 1024 {
			ac := x - 0.42
			sumSqIn += ac * ac
			sumSqOut += y * y
		}
	}
	rmsRatio := math.Sqrt(sumSqOut / sumSqIn)
	if rmsRatio < 0.985 || rmsRatio > 1.015 {
		return false
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyStepAndPassband() {
		return 0xDEAD000100000001
	}

	// Test three realistic pole configs: standard R=0.995, 10 Hz cutoff, and 20 Hz cutoff.
	poles := [3]float64{
		0.995,
		PoleFromCutoff(10.0, sampleRate),
		PoleFromCutoff(20.0, 44100.0),
	}

	checksum := uint64(0xcbf29ce484222325)

	for pIdx, poleR := range poles {
		blocker := NewStereoDCBlocker(poleR, pIdx != 0)
		sr := sampleRate
		if pIdx == 2 {
			sr = 44100.0
		}

		var tailMeanL, tailMeanR float64
		for blk := 0; blk < numBlocks; blk++ {
			baseSample := blk * blockSize
			// Synthesize live microphone / synth stereo frame with subsonic DC bias,
			// 0.35 Hz thermal drift, abrupt DC step at block 4, and multi-harmonic audio.
			for i := 0; i < blockSize; i++ {
				t := float64(baseSample+i) / sr
				dcStep := 0.18
				if blk >= 4 && blk < 10 {
					dcStep = -0.34
				} else if blk >= 10 {
					dcStep = 0.27
				}
				driftL := 0.08 * math.Sin(2.0*math.Pi*0.35*t)
				driftR := 0.07 * math.Cos(2.0*math.Pi*0.42*t)

				audioL := 0.32*math.Sin(2.0*math.Pi*220.0*t) +
					0.16*math.Sin(2.0*math.Pi*660.0*t+0.4) +
					0.08*math.Sin(2.0*math.Pi*2450.0*t)
				audioR := 0.30*math.Sin(2.0*math.Pi*220.5*t+0.7) +
					0.15*math.Cos(2.0*math.Pi*880.0*t) +
					0.09*math.Sin(2.0*math.Pi*3120.0*t)

				bufL[i] = dcStep + driftL + audioL
				bufR[i] = -0.75*dcStep + driftR + audioR
			}

			blocker.ProcessStereoBlock(bufL[:], bufR[:])

			for i := 0; i < blockSize; i++ {
				if blk >= numBlocks-2 {
					tailMeanL += bufL[i]
					tailMeanR += bufR[i]
				}
				if (i & 7) == 0 {
					checksum = mix64(checksum, quantizeSample(bufL[i]))
					checksum = mix64(checksum, quantizeSample(bufR[i]))
				}
			}
		}

		// Verify DC residual in settled tail blocks is near zero
		invTail := 1.0 / float64(2*blockSize)
		if math.Abs(tailMeanL*invTail) > 0.02 || math.Abs(tailMeanR*invTail) > 0.02 {
			return 0xDEAD000100000002 | uint64(pIdx)
		}
	}

	return checksum
}

func main() {}
