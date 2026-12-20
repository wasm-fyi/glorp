package main

import "math"

const (
	sampleRate = 48000.0
	twoPi      = 2.0 * math.Pi
)

var gFrame [nsdfWindowSize]float64

func fnvMix64(h, v uint64) uint64 {
	h ^= v
	h *= 0x100000001b3
	return h
}

func synthRichTone(freqHz, harmonicTilt, phase float64, noiseAmp float64, seed uint64) {
	rng := seed
	for i := 0; i < nsdfWindowSize; i++ {
		t := float64(i) / sampleRate
		// Harmonic-rich tone (fundamental + strong 2nd, 3rd, 4th harmonics)
		// to specifically stress octave-error resistance.
		s := 0.55*math.Sin(twoPi*freqHz*t+phase) +
			harmonicTilt*0.50*math.Sin(twoPi*2.0*freqHz*t+phase*1.3) +
			harmonicTilt*0.35*math.Sin(twoPi*3.0*freqHz*t+0.4) +
			harmonicTilt*0.20*math.Sin(twoPi*4.0*freqHz*t+0.9)

		if noiseAmp > 0.0 {
			rng = rng*6364136223846793005 + 1442695040888963407
			n := (float64(int32(rng>>33)) / 2147483648.0)
			s += noiseAmp * n
		}
		gFrame[i] = s
	}
}

func verifyAccuracy() bool {
	// 1. Silence must be unvoiced
	for i := 0; i < nsdfWindowSize; i++ {
		gFrame[i] = 0.0
	}
	if detectPitchMPM(gFrame[:], sampleRate).Voiced {
		return false
	}

	// 2. Strong-2nd-harmonic tone at A2 (110 Hz) and E4 (329.63 Hz) must not octave-jump
	tests := []float64{110.0, 261.6256, 329.6276, 440.0, 783.9909}
	for idx, f := range tests {
		synthRichTone(f, 0.85, 0.25*float64(idx), 0.02, uint64(0x5017+idx))
		est := detectPitchMPM(gFrame[:], sampleRate)
		if !est.Voiced {
			return false
		}
		relErr := math.Abs(est.FreqHz-f) / f
		if relErr > 0.008 {
			return false
		}
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyAccuracy() {
		return 0xDEAD000400000001
	}

	var checksum uint64 = 0xcbf29ce484222325

	// Track a 24-frame monophonic vibrato/glide musical phrase
	baseNotes := [8]float64{110.0, 146.83, 196.0, 246.94, 329.63, 440.0, 523.25, 659.25}
	for frame := 0; frame < 32; frame++ {
		base := baseNotes[frame%len(baseNotes)]
		vibrato := 1.0 + 0.012*math.Sin(float64(frame)*0.7)
		freq := base * vibrato
		tilt := 0.35 + 0.08*float64(frame&7)
		synthRichTone(freq, tilt, float64(frame)*0.41, 0.03, 0x4D504D5F50495443+uint64(frame)*131)

		est := detectPitchMPM(gFrame[:], sampleRate)
		if !est.Voiced {
			return 0xDEAD000400000002
		}

		// Check no octave error (< 1.5% relative error)
		if math.Abs(est.FreqHz-freq)/freq > 0.015 {
			return 0xDEAD000400000003
		}

		qFreq := uint64(math.Round(est.FreqHz * 1000.0))
		qClarity := uint64(math.Round(est.Clarity * 100000.0))
		qMidi := uint64(math.Round(est.MidiNote * 1000.0))
		checksum = fnvMix64(checksum, qFreq)
		checksum = fnvMix64(checksum, qClarity)
		checksum = fnvMix64(checksum, qMidi)
	}

	return checksum
}
