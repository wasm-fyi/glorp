package main

import "hash/crc32"

var (
	gCtc   Z80CTC
	gPio   Z80PIO
	gTrace [4096]byte
)

func main() {}

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gCtc.Reset()
	gPio.Reset()

	// Program Z80-CTC base IM2 vector = 0x40 (Ch0..Ch3 -> 0x40, 0x42, 0x44, 0x46)
	gCtc.Write(0, 0x40)
	// Ch0: Timer mode, prescaler=16, auto-trigger, TC=3, EI (interrupt every 48 clocks)
	gCtc.Write(0, 0x85)
	gCtc.Write(0, 3)
	// Ch1: Counter mode (cascaded from Ch0 ZC/TO), rising edge, TC=4, EI
	gCtc.Write(1, 0xD5)
	gCtc.Write(1, 4)
	// Ch2: Timer mode, prescaler=256, trigger on rising CLK/TRG, TC=2, EI
	gCtc.Write(2, 0xBD)
	gCtc.Write(2, 2)
	// Ch3: Counter mode on external falling pulse, TC=5, EI
	gCtc.Write(3, 0xC5)
	gCtc.Write(3, 5)

	// Program Z80-PIO (daisy-chained downstream of CTC: CTC IEO -> PIO IEI)
	// Port A: vector 0x60, Mode 3 (Bit Control), bits 0..3 input, bits 4..7 output
	gPio.WriteCtrl(0, 0x60)
	gPio.WriteCtrl(0, 0xCF) // Mode 3
	gPio.WriteCtrl(0, 0x0F) // I/O dir mask: low nibble inputs, high nibble outputs
	// Interrupt control: EI=1, AND=1, active-high=1, mask-follows=1 -> 0xF7; mask=0xF0 (watch bits 0..3)
	gPio.WriteCtrl(0, 0xF7)
	gPio.WriteCtrl(0, 0xF0)
	gPio.WriteData(0, 0xA0)

	// Port B: vector 0x62, Mode 3 (Bit Control), all input, OR-low match on bits 0,1,4
	gPio.WriteCtrl(1, 0x62)
	gPio.WriteCtrl(1, 0xCF) // Mode 3
	gPio.WriteCtrl(1, 0xFF) // all inputs
	// EI=1, AND=0, active-low=0, mask-follows=1 -> 0x97; mask=0xEC (watch bits 0,1,4)
	gPio.WriteCtrl(1, 0x97)
	gPio.WriteCtrl(1, 0xEC)

	tracePos := 0
	digest := uint64(14695981039346656037)
	var isrDepth uint8
	var isrCountdown uint16
	var intAckCount uint32
	var retiCount uint32

	for clk := uint32(0); clk < 4096; clk++ {
		// External trigger signals on CTC Ch2 and Ch3
		var extTrg uint8
		if (clk % 29) < 10 {
			extTrg |= 1 << 2
		}
		if (clk % 17) < 5 {
			extTrg |= 1 << 3
		}
		// Cascade Ch0 ZC/TO into Ch1 CLK/TRG on next step
		zcPrev := gCtc.Step(extTrg)
		if (zcPrev & 1) != 0 {
			gCtc.Step(extTrg | (1 << 1))
		} else {
			gCtc.Step(extTrg)
		}

		// Drive dynamic external pins onto PIO Port A & B
		pinA := uint8(((clk * 7) ^ (clk >> 3)) & 0x0F)
		pinB := uint8(((clk * 13) + 0x11) & 0xFF)
		gPio.SetPins(0, pinA, (clk&7) == 0)
		gPio.SetPins(1, pinB, (clk&15) == 0)

		// Daisy-chain IEI/IEO arbitration: CPU polls CTC then PIO
		if gCtc.HasInt(true) || gPio.HasInt(gCtc.HasInt(false) == false && !gCtc.ch[0].underService && !gCtc.ch[1].underService && !gCtc.ch[2].underService && !gCtc.ch[3].underService) {
			vec, handled, ieo := gCtc.AckInt(true)
			if !handled {
				vec, handled, _ = gPio.AckInt(ieo)
			}
			if handled {
				intAckCount++
				isrDepth++
				isrCountdown = 6 + uint16(vec&0x0F)
				if tracePos < len(gTrace) {
					gTrace[tracePos] = vec
					tracePos++
				}
				digest = fnv64(digest, uint64(vec)|(uint64(isrDepth)<<8))
			}
		}

		// Simulate CPU completing ISR and broadcasting RETI (0xED 0x4D) along IEI/IEO chain
		if isrDepth > 0 {
			if isrCountdown > 0 {
				isrCountdown--
			} else {
				handled, ieo := gCtc.Reti(true)
				if !handled {
					handled, _ = gPio.Reti(ieo)
				}
				if handled {
					retiCount++
					isrDepth--
					if isrDepth > 0 {
						isrCountdown = 5
					}
					pa := gPio.ReadData(0)
					pb := gPio.ReadData(1)
					if tracePos+1 < len(gTrace) {
						gTrace[tracePos] = pa
						gTrace[tracePos+1] = pb
						tracePos += 2
					}
				}
			}
		}

		if tracePos >= len(gTrace)-4 {
			c := crc32.ChecksumIEEE(gTrace[:tracePos])
			digest = fnv64(digest, uint64(c))
			tracePos = 0
		}
	}

	if tracePos > 0 {
		c := crc32.ChecksumIEEE(gTrace[:tracePos])
		digest = fnv64(digest, uint64(c))
	}

	for i := 0; i < 4; i++ {
		digest = fnv64(digest, uint64(gCtc.ch[i].zcCount))
	}
	digest = fnv64(digest, uint64(gPio.ports[0].matchCount))
	digest = fnv64(digest, uint64(gPio.ports[1].matchCount))
	digest = fnv64(digest, uint64(intAckCount)|(uint64(retiCount)<<32))
	return digest
}
