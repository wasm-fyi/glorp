package main

// Fixed-point XO-CHIP pattern audio synthesizer:
// XO-CHIP playback rate = 4000 * 2^((pitch - 64) / 48) Hz over 128-bit pattern.
// Using an exact 48-step integer 2^(k/48) multiplier table (scaled by 65536)
// ensures 100% bit-exact determinism across V8 and Wasmtime.

var pitchStep48 = [48]uint32{
	65536, 66489, 67456, 68437, 69433, 70442, 71467, 72506,
	73561, 74631, 75716, 76817, 77935, 79068, 80218, 81385,
	82569, 83770, 84988, 86224, 87478, 88751, 90041, 91351,
	92680, 94028, 95395, 96783, 98190, 99618, 101067, 102537,
	104029, 105542, 107077, 108634, 110214, 111817, 113444, 115094,
	116768, 118466, 120189, 121937, 123711, 125510, 127336, 129188,
}

type AudioSynth struct {
	phaseFP      uint32 // 16.16 fixed point position in [0..128)
	sampleCount  uint32
	pcmChecksum  uint64
}

func (a *AudioSynth) Reset() {
	a.phaseFP = 0
	a.sampleCount = 0
	a.pcmChecksum = 0xcbf29ce484222325
}

// Compute phase increment per 44100 Hz output sample in 16.16 fixed-point bit steps
func pitchToStepFP(pitch byte) uint32 {
	p := int(pitch) - 64
	oct := 0
	for p < 0 {
		p += 48
		oct--
	}
	for p >= 48 {
		p -= 48
		oct++
	}
	// Base at pitch=64 is 4000 Hz / 44100 Hz * 65536 = 5944.31 -> 5944
	// Use (4000 * pitchStep48[p]) / 44100 in 64-bit
	num := uint64(4000) * uint64(pitchStep48[p])
	step := uint32(num / 44100)
	if oct > 0 {
		step <<= uint(oct)
	} else if oct < 0 {
		step >>= uint(-oct)
	}
	if step == 0 {
		step = 1
	}
	return step
}

func (a *AudioSynth) RenderTick(pattern *[16]byte, pitch byte, st byte, numSamples int) {
	if st == 0 {
		return
	}
	step := pitchToStepFP(pitch)
	for i := 0; i < numSamples; i++ {
		bitIdx := (a.phaseFP >> 16) & 127
		byteIdx := bitIdx >> 3
		bitPos := 7 - (bitIdx & 7)
		bit := (pattern[byteIdx] >> bitPos) & 1
		var sample int32
		if bit != 0 {
			sample = 16384
		} else {
			sample = -16384
		}
		a.phaseFP = (a.phaseFP + step) & ((128 << 16) - 1)
		a.sampleCount++
		a.pcmChecksum = (a.pcmChecksum ^ uint64(uint32(sample))) * 1099511628211
	}
}
