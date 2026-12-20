package main

const (
	RamSize   = 65536
	FbW       = 128
	FbH       = 64
	FbSize    = FbW * FbH
	ProgBase  = 0x0200
)

var loresFont = [80]byte{
	0xF0, 0x90, 0x90, 0x90, 0xF0,
	0x20, 0x60, 0x20, 0x20, 0x70,
	0xF0, 0x10, 0xF0, 0x80, 0xF0,
	0xF0, 0x10, 0xF0, 0x10, 0xF0,
	0x90, 0x90, 0xF0, 0x10, 0x10,
	0xF0, 0x80, 0xF0, 0x10, 0xF0,
	0xF0, 0x80, 0xF0, 0x90, 0xF0,
	0xF0, 0x10, 0x20, 0x40, 0x40,
	0xF0, 0x90, 0xF0, 0x90, 0xF0,
	0xF0, 0x90, 0xF0, 0x10, 0xF0,
	0xF0, 0x90, 0xF0, 0x90, 0x90,
	0xE0, 0x90, 0xE0, 0x90, 0xE0,
	0xF0, 0x80, 0x80, 0x80, 0xF0,
	0xE0, 0x90, 0x90, 0x90, 0xE0,
	0xF0, 0x80, 0xF0, 0x80, 0xF0,
	0xF0, 0x80, 0xF0, 0x80, 0x80,
}

var hiresFont = [160]byte{
	0x7C, 0xC6, 0xCE, 0xD6, 0xE6, 0xC6, 0x7C, 0x00, 0x00, 0x00,
	0x18, 0x38, 0x78, 0x18, 0x18, 0x18, 0x7E, 0x00, 0x00, 0x00,
	0x7C, 0xC6, 0x06, 0x1C, 0x70, 0xC0, 0xFE, 0x00, 0x00, 0x00,
	0x7C, 0xC6, 0x06, 0x3C, 0x06, 0xC6, 0x7C, 0x00, 0x00, 0x00,
	0x0C, 0x1C, 0x3C, 0x6C, 0xFE, 0x0C, 0x0C, 0x00, 0x00, 0x00,
	0xFE, 0xC0, 0xFC, 0x06, 0x06, 0xC6, 0x7C, 0x00, 0x00, 0x00,
	0x3C, 0x60, 0xC0, 0xFC, 0xC6, 0xC6, 0x7C, 0x00, 0x00, 0x00,
	0xFE, 0x06, 0x0C, 0x18, 0x30, 0x30, 0x30, 0x00, 0x00, 0x00,
	0x7C, 0xC6, 0xC6, 0x7C, 0xC6, 0xC6, 0x7C, 0x00, 0x00, 0x00,
	0x7C, 0xC6, 0xC6, 0x7E, 0x06, 0x0C, 0x78, 0x00, 0x00, 0x00,
	0x38, 0x6C, 0xC6, 0xC6, 0xFE, 0xC6, 0xC6, 0x00, 0x00, 0x00,
	0xFC, 0xC6, 0xC6, 0xFC, 0xC6, 0xC6, 0xFC, 0x00, 0x00, 0x00,
	0x7C, 0xC6, 0xC0, 0xC0, 0xC0, 0xC6, 0x7C, 0x00, 0x00, 0x00,
	0xF8, 0xCC, 0xC6, 0xC6, 0xC6, 0xCC, 0xF8, 0x00, 0x00, 0x00,
	0xFE, 0xC0, 0xC0, 0xFC, 0xC0, 0xC0, 0xFE, 0x00, 0x00, 0x00,
	0xFE, 0xC0, 0xC0, 0xFC, 0xC0, 0xC0, 0xC0, 0x00, 0x00, 0x00,
}

type XOChipVM struct {
	ram          [RamSize]byte
	planes       [2][FbSize]byte
	v            [16]byte
	rpl          [16]byte
	stack        [16]uint16
	keys         [16]byte
	audioPattern [16]byte

	pc         uint16
	regI       uint16
	sp         byte
	dt         byte
	st         byte
	pitch      byte
	planeMask  byte
	hires      bool
	halted     bool
	rng        uint32
	cycles     uint32
	collisions uint32
	audio      AudioSynth
}

func (vm *XOChipVM) Reset(seed uint32) {
	for i := 0; i < RamSize; i++ {
		vm.ram[i] = 0
	}
	for p := 0; p < 2; p++ {
		for i := 0; i < FbSize; i++ {
			vm.planes[p][i] = 0
		}
	}
	for i := 0; i < 16; i++ {
		vm.v[i] = 0
		vm.rpl[i] = 0
		vm.stack[i] = 0
		vm.keys[i] = 0
		vm.audioPattern[i] = 0
	}
	for i := 0; i < 80; i++ {
		vm.ram[i] = loresFont[i]
	}
	for i := 0; i < 160; i++ {
		vm.ram[0x050+i] = hiresFont[i]
	}
	vm.pc = ProgBase
	vm.regI = 0
	vm.sp = 0
	vm.dt = 0
	vm.st = 0
	vm.pitch = 64
	vm.planeMask = 1
	vm.hires = false
	vm.halted = false
	if seed == 0 {
		seed = 0x13579BDF
	}
	vm.rng = seed
	vm.cycles = 0
	vm.collisions = 0
	vm.audio.Reset()
}

func (vm *XOChipVM) fetch16() uint16 {
	hi := uint16(vm.ram[vm.pc])
	lo := uint16(vm.ram[vm.pc+1])
	vm.pc += 2
	return (hi << 8) | lo
}

func (vm *XOChipVM) skipNext() {
	nextOp := (uint16(vm.ram[vm.pc]) << 8) | uint16(vm.ram[vm.pc+1])
	if nextOp == 0xF000 {
		vm.pc += 4
	} else {
		vm.pc += 2
	}
}

func (vm *XOChipVM) nextRngByte() byte {
	x := vm.rng
	x ^= x << 13
	x ^= x >> 17
	x ^= x << 5
	vm.rng = x
	return byte(x & 0xFF)
}

func (vm *XOChipVM) clearActivePlanes() {
	for p := 0; p < 2; p++ {
		if (vm.planeMask & (1 << uint(p))) != 0 {
			for i := 0; i < FbSize; i++ {
				vm.planes[p][i] = 0
			}
		}
	}
}

func (vm *XOChipVM) scrollDown(n int) {
	if n == 0 {
		return
	}
	shift := n
	if !vm.hires {
		shift = n * 2
	}
	for p := 0; p < 2; p++ {
		if (vm.planeMask & (1 << uint(p))) == 0 {
			continue
		}
		if shift >= FbH {
			for i := 0; i < FbSize; i++ {
				vm.planes[p][i] = 0
			}
			continue
		}
		for y := FbH - 1; y >= shift; y-- {
			dst := y * FbW
			src := (y - shift) * FbW
			for x := 0; x < FbW; x++ {
				vm.planes[p][dst+x] = vm.planes[p][src+x]
			}
		}
		for y := 0; y < shift; y++ {
			dst := y * FbW
			for x := 0; x < FbW; x++ {
				vm.planes[p][dst+x] = 0
			}
		}
	}
}

func (vm *XOChipVM) scrollUp(n int) {
	if n == 0 {
		return
	}
	shift := n
	if !vm.hires {
		shift = n * 2
	}
	for p := 0; p < 2; p++ {
		if (vm.planeMask & (1 << uint(p))) == 0 {
			continue
		}
		if shift >= FbH {
			for i := 0; i < FbSize; i++ {
				vm.planes[p][i] = 0
			}
			continue
		}
		for y := 0; y < FbH-shift; y++ {
			dst := y * FbW
			src := (y + shift) * FbW
			for x := 0; x < FbW; x++ {
				vm.planes[p][dst+x] = vm.planes[p][src+x]
			}
		}
		for y := FbH - shift; y < FbH; y++ {
			dst := y * FbW
			for x := 0; x < FbW; x++ {
				vm.planes[p][dst+x] = 0
			}
		}
	}
}

func (vm *XOChipVM) scrollRight4() {
	shift := 4
	if !vm.hires {
		shift = 8
	}
	for p := 0; p < 2; p++ {
		if (vm.planeMask & (1 << uint(p))) == 0 {
			continue
		}
		for y := 0; y < FbH; y++ {
			row := y * FbW
			for x := FbW - 1; x >= shift; x-- {
				vm.planes[p][row+x] = vm.planes[p][row+x-shift]
			}
			for x := 0; x < shift; x++ {
				vm.planes[p][row+x] = 0
			}
		}
	}
}

func (vm *XOChipVM) scrollLeft4() {
	shift := 4
	if !vm.hires {
		shift = 8
	}
	for p := 0; p < 2; p++ {
		if (vm.planeMask & (1 << uint(p))) == 0 {
			continue
		}
		for y := 0; y < FbH; y++ {
			row := y * FbW
			for x := 0; x < FbW-shift; x++ {
				vm.planes[p][row+x] = vm.planes[p][row+x+shift]
			}
			for x := FbW - shift; x < FbW; x++ {
				vm.planes[p][row+x] = 0
			}
		}
	}
}

func (vm *XOChipVM) drawSprite(vx, vy, n byte) {
	vm.v[0xF] = 0
	var addr uint16 = vm.regI

	for p := 0; p < 2; p++ {
		if (vm.planeMask & (1 << uint(p))) == 0 {
			continue
		}
		if vm.hires {
			x0 := int(vx & 127)
			y0 := int(vy & 63)
			if n == 0 {
				for row := 0; row < 16; row++ {
					py := (y0 + row) & 63
					bits := (uint16(vm.ram[addr]) << 8) | uint16(vm.ram[addr+1])
					addr += 2
					for col := 0; col < 16; col++ {
						if (bits & (0x8000 >> uint(col))) == 0 {
							continue
						}
						px := (x0 + col) & 127
						idx := py*FbW + px
						if vm.planes[p][idx] != 0 {
							vm.v[0xF] = 1
							vm.collisions++
						}
						vm.planes[p][idx] ^= 1
					}
				}
			} else {
				for row := 0; row < int(n); row++ {
					py := (y0 + row) & 63
					bits := vm.ram[addr]
					addr++
					for col := 0; col < 8; col++ {
						if (bits & (0x80 >> uint(col))) == 0 {
							continue
						}
						px := (x0 + col) & 127
						idx := py*FbW + px
						if vm.planes[p][idx] != 0 {
							vm.v[0xF] = 1
							vm.collisions++
						}
						vm.planes[p][idx] ^= 1
					}
				}
			}
		} else {
			x0 := int(vx & 63)
			y0 := int(vy & 31)
			rows := int(n)
			if rows == 0 {
				rows = 16
			}
			for row := 0; row < rows; row++ {
				py := (y0 + row) & 31
				bits := vm.ram[addr]
				addr++
				for col := 0; col < 8; col++ {
					if (bits & (0x80 >> uint(col))) == 0 {
						continue
					}
					px := (x0 + col) & 63
					i00 := (py*2)*FbW + px*2
					if vm.planes[p][i00] != 0 {
						vm.v[0xF] = 1
						vm.collisions++
					}
					vm.planes[p][i00] ^= 1
					vm.planes[p][i00+1] ^= 1
					vm.planes[p][i00+FbW] ^= 1
					vm.planes[p][i00+FbW+1] ^= 1
				}
			}
		}
	}
}

func (vm *XOChipVM) TickTimers() {
	if vm.dt > 0 {
		vm.dt--
	}
	if vm.st > 0 {
		vm.audio.RenderTick(&vm.audioPattern, vm.pitch, vm.st, 64)
		vm.st--
	}
}

func (vm *XOChipVM) Step() bool {
	if vm.halted {
		return false
	}

	op := vm.fetch16()
	vm.cycles++

	hi := byte((op >> 12) & 0xF)
	x := byte((op >> 8) & 0xF)
	y := byte((op >> 4) & 0xF)
	n := byte(op & 0xF)
	nn := byte(op & 0xFF)
	nnn := op & 0x0FFF

	switch hi {
	case 0x0:
		if (op & 0xFFF0) == 0x00C0 {
			vm.scrollDown(int(n))
		} else if (op & 0xFFF0) == 0x00D0 {
			vm.scrollUp(int(n))
		} else {
			switch op {
			case 0x00E0:
				vm.clearActivePlanes()
			case 0x00EE:
				if vm.sp > 0 {
					vm.sp--
					vm.pc = vm.stack[vm.sp]
				}
			case 0x00FB:
				vm.scrollRight4()
			case 0x00FC:
				vm.scrollLeft4()
			case 0x00FD:
				vm.halted = true
			case 0x00FE:
				vm.hires = false
			case 0x00FF:
				vm.hires = true
			}
		}
	case 0x1:
		vm.pc = nnn
	case 0x2:
		if vm.sp < 16 {
			vm.stack[vm.sp] = vm.pc
			vm.sp++
		}
		vm.pc = nnn
	case 0x3:
		if vm.v[x] == nn {
			vm.skipNext()
		}
	case 0x4:
		if vm.v[x] != nn {
			vm.skipNext()
		}
	case 0x5:
		switch n {
		case 0:
			if vm.v[x] == vm.v[y] {
				vm.skipNext()
			}
		case 2:
			// 5XY2: Save VX..VY inclusive
			if x <= y {
				for i := int(x); i <= int(y); i++ {
					vm.ram[vm.regI+uint16(i-int(x))] = vm.v[i]
				}
			} else {
				for i := 0; i <= int(x-y); i++ {
					vm.ram[vm.regI+uint16(i)] = vm.v[int(x)-i]
				}
			}
		case 3:
			// 5XY3: Load VX..VY inclusive
			if x <= y {
				for i := int(x); i <= int(y); i++ {
					vm.v[i] = vm.ram[vm.regI+uint16(i-int(x))]
				}
			} else {
				for i := 0; i <= int(x-y); i++ {
					vm.v[int(x)-i] = vm.ram[vm.regI+uint16(i)]
				}
			}
		}
	case 0x6:
		vm.v[x] = nn
	case 0x7:
		vm.v[x] += nn
	case 0x8:
		switch n {
		case 0x0:
			vm.v[x] = vm.v[y]
		case 0x1:
			vm.v[x] |= vm.v[y]
		case 0x2:
			vm.v[x] &= vm.v[y]
		case 0x3:
			vm.v[x] ^= vm.v[y]
		case 0x4:
			s := uint16(vm.v[x]) + uint16(vm.v[y])
			vm.v[x] = byte(s & 0xFF)
			if s > 0xFF {
				vm.v[0xF] = 1
			} else {
				vm.v[0xF] = 0
			}
		case 0x5:
			var b byte
			if vm.v[x] >= vm.v[y] {
				b = 1
			}
			vm.v[x] -= vm.v[y]
			vm.v[0xF] = b
		case 0x6:
			lsb := vm.v[y] & 1
			vm.v[x] = vm.v[y] >> 1
			vm.v[0xF] = lsb
		case 0x7:
			var b byte
			if vm.v[y] >= vm.v[x] {
				b = 1
			}
			vm.v[x] = vm.v[y] - vm.v[x]
			vm.v[0xF] = b
		case 0xE:
			msb := (vm.v[y] >> 7) & 1
			vm.v[x] = vm.v[y] << 1
			vm.v[0xF] = msb
		}
	case 0x9:
		if n == 0 && vm.v[x] != vm.v[y] {
			vm.skipNext()
		}
	case 0xA:
		vm.regI = nnn
	case 0xB:
		vm.pc = nnn + uint16(vm.v[0])
	case 0xC:
		vm.v[x] = vm.nextRngByte() & nn
	case 0xD:
		vm.drawSprite(vm.v[x], vm.v[y], n)
	case 0xE:
		if nn == 0x9E {
			if vm.keys[vm.v[x]&0xF] != 0 {
				vm.skipNext()
			}
		} else if nn == 0xA1 {
			if vm.keys[vm.v[x]&0xF] == 0 {
				vm.skipNext()
			}
		}
	case 0xF:
		if op == 0xF000 {
			vm.regI = vm.fetch16()
		} else if (op & 0xF0FF) == 0xF001 {
			vm.planeMask = x & 3
		} else if op == 0xF002 {
			for i := 0; i < 16; i++ {
				vm.audioPattern[i] = vm.ram[vm.regI+uint16(i)]
			}
		} else {
			switch nn {
			case 0x07:
				vm.v[x] = vm.dt
			case 0x15:
				vm.dt = vm.v[x]
			case 0x18:
				vm.st = vm.v[x]
			case 0x1E:
				vm.regI += uint16(vm.v[x])
			case 0x29:
				vm.regI = uint16(vm.v[x]&0xF) * 5
			case 0x30:
				vm.regI = 0x050 + uint16(vm.v[x]&0xF)*10
			case 0x33:
				val := vm.v[x]
				vm.ram[vm.regI] = val / 100
				vm.ram[vm.regI+1] = (val / 10) % 10
				vm.ram[vm.regI+2] = val % 10
			case 0x3A:
				vm.pitch = vm.v[x]
			case 0x55:
				for i := uint16(0); i <= uint16(x); i++ {
					vm.ram[vm.regI+i] = vm.v[i]
				}
				vm.regI += uint16(x) + 1
			case 0x65:
				for i := uint16(0); i <= uint16(x); i++ {
					vm.v[i] = vm.ram[vm.regI+i]
				}
				vm.regI += uint16(x) + 1
			case 0x75:
				for i := 0; i <= int(x); i++ {
					vm.rpl[i] = vm.v[i]
				}
			case 0x85:
				for i := 0; i <= int(x); i++ {
					vm.v[i] = vm.rpl[i]
				}
			}
		}
	}
	return true
}
