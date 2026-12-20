package main

const (
	AddrDualSprite16 = 0x4200
	AddrAudioPat0    = 0x5000
	AddrAudioPat1    = 0x5010
	AddrRangeBuf     = 0x8400
	SubColorScroll   = 0x0420
)

func emit16(vm *XOChipVM, addr uint16, op uint16) uint16 {
	vm.ram[addr] = byte(op >> 8)
	vm.ram[addr+1] = byte(op & 0xFF)
	return addr + 2
}

func loadXOChipProgram(vm *XOChipVM) {
	// Populate 64-byte dual-plane 16x16 sprite at 0x4200 (16-bit extended address!)
	for r := 0; r < 16; r++ {
		p0 := uint16(0xFFFF) >> uint(r&3)
		p1 := uint16(0x0FF0) ^ uint16(r*0x0111)
		vm.ram[AddrDualSprite16+r*2] = byte(p0 >> 8)
		vm.ram[AddrDualSprite16+r*2+1] = byte(p0 & 0xFF)
		vm.ram[AddrDualSprite16+32+r*2] = byte(p1 >> 8)
		vm.ram[AddrDualSprite16+32+r*2+1] = byte(p1 & 0xFF)
	}

	// Two distinct 16-byte audio patterns at 0x5000 and 0x5010
	for i := 0; i < 16; i++ {
		if (i & 1) == 0 {
			vm.ram[AddrAudioPat0+i] = 0xF0
		} else {
			vm.ram[AddrAudioPat0+i] = 0x0F
		}
		vm.ram[AddrAudioPat1+i] = byte((i*37 + 0x55) ^ 0xAA)
	}

	a := uint16(ProgBase)

	// Enable hi-res 128x64 and both bitplanes (planeMask = 3)
	a = emit16(vm, a, 0x00FF)
	a = emit16(vm, a, 0xF301) // FN01 with N=3 -> planeMask = 3
	a = emit16(vm, a, 0x00E0) // CLS both planes

	// Verify 4-byte skip over F000 NNNN:
	a = emit16(vm, a, 0x6042) // V0 = 0x42
	a = emit16(vm, a, 0x3042) // SE V0, 0x42 (MUST skip next 4-byte F000 9999!)
	a = emit16(vm, a, 0xF000)
	a = emit16(vm, a, 0x9999) // Must NOT become I!

	// Load real 16-bit sprite address 0x4200 via F000 NNNN
	a = emit16(vm, a, 0xF000)
	a = emit16(vm, a, AddrDualSprite16)

	// Blit 4-color dual-plane 16x16 sprite at (16, 12) and overlapping (22, 16)
	a = emit16(vm, a, 0x6110) // V1 = 16
	a = emit16(vm, a, 0x620C) // V2 = 12
	a = emit16(vm, a, 0xD120) // DRW V1, V2, 0 (64 bytes consumed across planes 0 & 1)
	a = emit16(vm, a, 0x6116) // V1 = 22
	a = emit16(vm, a, 0x6210) // V2 = 16
	a = emit16(vm, a, 0xD120) // DRW V1, V2, 0 (triggers collision VF=1)

	// Call dual-plane scroll & audio sweep subroutine
	a = emit16(vm, a, 0x2000|SubColorScroll)

	// Range save/load test (5XY2 / 5XY3) using 16-bit I = 0x8400
	a = emit16(vm, a, 0xF000)
	a = emit16(vm, a, AddrRangeBuf)
	a = emit16(vm, a, 0x63A1)
	a = emit16(vm, a, 0x64B2)
	a = emit16(vm, a, 0x65C3)
	a = emit16(vm, a, 0x66D4)
	a = emit16(vm, a, 0x67E5)
	a = emit16(vm, a, 0x5732) // Reverse save V7..V3 to [0x8400..0x8404]
	a = emit16(vm, a, 0x5373) // Forward load V3..V7 from [0x8400..0x8404] (reverses values!)
	a = emit16(vm, a, 0xF775) // Save V0..V7 to RPL

	// Load second audio pattern at 0x5010, pitch 88, ST = 4
	a = emit16(vm, a, 0xF000)
	a = emit16(vm, a, AddrAudioPat1)
	a = emit16(vm, a, 0xF002) // Load 16-byte audio pattern
	a = emit16(vm, a, 0x6858) // V8 = 88
	a = emit16(vm, a, 0xF83A) // Set pitch = V8
	a = emit16(vm, a, 0x6904) // V9 = 4
	a = emit16(vm, a, 0xF918) // ST = 4

	// Wait until ST == 0 while rendering audio
	waitAudio := a
	a = emit16(vm, a, 0xC0FF) // RND V0, 0xFF (keeps CPU active)
	a = emit16(vm, a, 0xF107) // V1 = DT
	a = emit16(vm, a, 0x4100) // SNE V1, 0
	a = emit16(vm, a, 0x1000|(a+4))
	a = emit16(vm, a, 0x1000|waitAudio)

	a = emit16(vm, a, 0x00FD) // EXIT

	// Subroutine at 0x0420: selective plane scrolling + first audio pattern
	s := uint16(SubColorScroll)
	s = emit16(vm, s, 0xF000)
	s = emit16(vm, s, AddrAudioPat0)
	s = emit16(vm, s, 0xF002)
	s = emit16(vm, s, 0x6A30) // VA = 48
	s = emit16(vm, s, 0xFA3A) // Pitch = 48
	s = emit16(vm, s, 0x6B06)
	s = emit16(vm, s, 0xFB18) // ST = 6
	s = emit16(vm, s, 0x6B0C)
	s = emit16(vm, s, 0xFB15) // DT = 12

	// Scroll Plane 1 up 3 and right 4
	s = emit16(vm, s, 0xF201) // planeMask = 2 (Plane 1 only)
	s = emit16(vm, s, 0x00D3) // Scroll UP 3
	s = emit16(vm, s, 0x00FB) // Scroll RIGHT 4
	// Scroll Plane 0 down 2 and left 4
	s = emit16(vm, s, 0xF101) // planeMask = 1 (Plane 0 only)
	s = emit16(vm, s, 0x00C2) // Scroll DOWN 2
	s = emit16(vm, s, 0x00FC) // Scroll LEFT 4
	s = emit16(vm, s, 0xF301) // Restore planeMask = 3

	// Draw hi-res font digits onto both planes using 32-byte strides
	s = emit16(vm, s, 0x6C08) // VC = 8
	s = emit16(vm, s, 0x6D04) // VD = 4
	s = emit16(vm, s, 0x6E2E) // VE = 46
	s = emit16(vm, s, 0xFC30) // I = hires font(8)
	s = emit16(vm, s, 0xF101) // Plane 0 only for single-plane font
	s = emit16(vm, s, 0xDDEA) // DRW VD, VE, 10
	s = emit16(vm, s, 0xF301) // Restore planeMask = 3
	s = emit16(vm, s, 0x00EE) // RET
}
