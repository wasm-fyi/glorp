package main

var gPit Pit8253

func fnvMix(h uint64, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

//go:wasmexport benchmark
func benchmark() uint64 {
	pit := &gPit
	pit.Reset()

	hash := uint64(14695981039346656037)

	// Phase 1: Mode 0 (Ch0 binary), Mode 2 (Ch1 BCD rate gen), Mode 3 (Ch2 odd square wave)
	// Ch0: SC=0, RW=3 (LSB+MSB), Mode=0, Binary -> 0x30
	pit.WritePort(3, 0x30)
	pit.WritePort(0, 23)
	pit.WritePort(0, 0)

	// Ch1: SC=1, RW=3 (LSB+MSB), Mode=2, BCD -> 0x75
	pit.WritePort(3, 0x75)
	pit.WritePort(1, 0x15) // BCD 15
	pit.WritePort(1, 0x00)

	// Ch2: SC=2, RW=3 (LSB+MSB), Mode=3, Binary, odd count 11 -> 0xB6
	pit.WritePort(3, 0xB6)
	pit.WritePort(2, 11)
	pit.WritePort(2, 0)

	pit.ClockAll(40, &hash)

	// Counter Latch Command on Ch1 & Ch2 (SC=1/2, RW=0) + two-byte latched read
	pit.WritePort(3, 0x40)
	pit.WritePort(3, 0x80)
	hash = fnvMix(hash, uint64(pit.ReadPort(1)))
	hash = fnvMix(hash, uint64(pit.ReadPort(1)))
	hash = fnvMix(hash, uint64(pit.ReadPort(2)))
	hash = fnvMix(hash, uint64(pit.ReadPort(2)))

	pit.ClockAll(80, &hash)

	// Phase 2: Gate gating & Mode 1 (Ch0 one-shot), Mode 4 (Ch1 SW strobe), Mode 5 (Ch2 HW strobe)
	pit.SetGate(0, false)
	pit.WritePort(3, 0x32) // Ch0 Mode 1 binary
	pit.WritePort(0, 12)
	pit.WritePort(0, 0)

	pit.WritePort(3, 0x78) // Ch1 Mode 4 binary
	pit.WritePort(1, 18)
	pit.WritePort(1, 0)

	pit.SetGate(2, false)
	pit.WritePort(3, 0xB9) // Ch2 Mode 5 BCD
	pit.WritePort(2, 0x20) // BCD 20
	pit.WritePort(2, 0x00)

	pit.ClockAll(10, &hash)
	// Rising GATE triggers Ch0 (Mode 1) and Ch2 (Mode 5)
	pit.SetGate(0, true)
	pit.SetGate(2, true)
	pit.ClockAll(35, &hash)

	// Retrigger Ch0 one-shot mid-pulse
	pit.SetGate(0, false)
	pit.ClockAll(2, &hash)
	pit.SetGate(0, true)
	pit.ClockAll(40, &hash)

	// Phase 3: Large 4-digit BCD countdown (0x1005 -> 0x0998) across nibble borrow boundaries
	pit.WritePort(3, 0x71) // Ch1 Mode 0, RW=3, BCD
	pit.WritePort(1, 0x05)
	pit.WritePort(1, 0x10) // BCD 1005
	pit.ClockAll(18, &hash)

	// Latch & read BCD 0987
	pit.WritePort(3, 0x40)
	lo := pit.ReadPort(1)
	hi := pit.ReadPort(1)
	hash = fnvMix(hash, (uint64(hi)<<8)|uint64(lo))

	// Unlatched LSB/MSB direct read on Ch0 and Ch2
	hash = fnvMix(hash, uint64(pit.ReadPort(0)))
	hash = fnvMix(hash, uint64(pit.ReadPort(0)))
	hash = fnvMix(hash, uint64(pit.ReadPort(2)))
	hash = fnvMix(hash, uint64(pit.ReadPort(2)))

	return hash
}

func main() {}
