package main

var gYm YM2612

var fnumScale = [8]uint16{644, 723, 811, 860, 965, 1083, 1216, 1288}

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gYm.Reset()
	h := uint64(14695981039346656037)

	// Enable global LFO (freq = 3 -> ~5.5 Hz vibrato/tremolo)
	gYm.WritePort(0, 0x22, 0x08|3)

	for step := 0; step < 8; step++ {
		// Load patches covering all 8 FM connection algorithms across 6 channels
		for c := 0; c < 5; c++ {
			patchIdx := (step + c) & 7
			loadPatch(&gYm, c, &patchBank[patchIdx])
			block := byte(2 + ((c + step) & 3))
			fnum := fnumScale[(step+c*2)&7]
			setNote(&gYm, c, block, fnum)
			keyControl(&gYm, c, 0x0F)
		}

		// Alternate Channel 6 between FM ALG 7 and 8-bit PCM DAC mode
		if (step & 1) == 0 {
			gYm.WritePort(0, 0x2B, 0x00)
			loadPatch(&gYm, 5, &patchBank[7])
			setNote(&gYm, 5, 4, fnumScale[step&7])
			keyControl(&gYm, 5, 0x0F)
		} else {
			keyControl(&gYm, 5, 0x00)
			gYm.WritePort(0, 0x2B, 0x80)
		}

		// Render 512 stereo FM samples per step (4096 stereo samples total)
		for s := 0; s < 512; s++ {
			if (step&1) != 0 && (s&7) == 0 {
				// Feed decaying kick/snare PCM waveform to Ch6 DAC
				env := 127 - (s >> 2)
				if env < 0 {
					env = 0
				}
				wave := int32((s*9)&31) - 16
				dacVal := uint32(128 + ((wave * int32(env)) >> 5))
				gYm.WritePort(0, 0x2A, dacVal)
			}
			// Key-off halfway through step to exercise Release envelope phase
			if s == 384 {
				for c := 0; c < 5; c++ {
					keyControl(&gYm, c, 0x00)
				}
			}

			l, r := gYm.StepSample()
			h = fnv64(h, (uint64(uint32(l))<<32)|uint64(uint32(r)))
		}

		// Hash internal PG/EG states
		for c := 0; c < 6; c++ {
			for op := 0; op < 4; op++ {
				h = fnv64(h, uint64(gYm.ch[c].ops[op].phase))
				h = fnv64(h, uint64(gYm.ch[c].ops[op].egLevel))
			}
		}
	}

	h = fnv64(h, uint64(gYm.lfoStep))
	h = fnv64(h, uint64(gYm.sampleCnt))
	return h
}

func main() {}
