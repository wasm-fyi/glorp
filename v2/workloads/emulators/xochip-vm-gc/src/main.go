package main

var gVM XOChipVM

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

//go:wasmexport benchmark
func benchmark() uint64 {
	h := uint64(14695981039346656037)

	for run := uint32(0); run < 3; run++ {
		gVM.Reset(0xA55A1234 ^ (run * 0x9E3779B9))
		loadXOChipProgram(&gVM)
		gVM.keys[run&0xF] = 1

		for gVM.cycles < 4000 && !gVM.halted {
			gVM.Step()
			if (gVM.cycles & 3) == 0 {
				gVM.TickTimers()
			}
		}

		// Drain remaining ST ticks if needed
		for i := 0; i < 10 && gVM.st > 0; i++ {
			gVM.TickTimers()
		}

		if !gVM.halted || gVM.collisions == 0 || gVM.audio.sampleCount == 0 {
			return 0xDEAD000100000000 | uint64(run)
		}
		// Verify range reverse/load worked: V3 should equal old V7 (0xE5)
		if gVM.v[3] != 0xE5 || gVM.v[7] != 0xA1 {
			return 0xDEAD000200000000 | uint64(gVM.v[3])
		}

		// Hash both 128x64 bitplanes combined as 2-bit pixels (4 pixels per byte)
		for i := 0; i < FbSize; i += 4 {
			packed := uint64(0)
			for b := 0; b < 4; b++ {
				px := (gVM.planes[0][i+b] & 1) | ((gVM.planes[1][i+b] & 1) << 1)
				packed |= uint64(px) << uint(b*2)
			}
			h = fnv64(h, packed)
		}
		for i := 0; i < 16; i++ {
			h = fnv64(h, uint64(gVM.v[i]))
			h = fnv64(h, uint64(gVM.rpl[i]))
		}
		h = fnv64(h, gVM.audio.pcmChecksum)
		h = fnv64(h, uint64(gVM.audio.sampleCount))
		h = fnv64(h, uint64(gVM.regI))
		h = fnv64(h, uint64(gVM.cycles))
	}

	return h
}

func main() {}
