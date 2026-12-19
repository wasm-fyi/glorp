package main

import "encoding/binary"

const ChipRAMSize = 512 * 1024
const ChipRAMMask = ChipRAMSize - 1

// Blitter registers matching OCS/ECS Agnus hardware layout
type Blitter struct {
	BLTCON0 uint16 // [15:12] ASH, [11:8] USEA/B/C/D, [7:0] LF minterms
	BLTCON1 uint16 // [15:12] BSH, [4] EFE, [3] IFE, [2] FCI, [1] DESC, [0] LINE
	BLTAFWM uint16
	BLTALWM uint16

	BLTAPT uint32
	BLTBPT uint32
	BLTCPT uint32
	BLTDPT uint32

	BLTAMOD int16
	BLTBMOD int16
	BLTCMOD int16
	BLTDMOD int16

	BLTADAT uint16
	BLTBDAT uint16
	BLTCDAT uint16

	ZeroFlag bool
	MintermLUT [256]uint8
}

func (b *Blitter) InitLUT() {
	for i := 0; i < 256; i++ {
		b.MintermLUT[i] = uint8(i)
	}
}

func readChip16(ram *[ChipRAMSize]byte, addr uint32) uint16 {
	a := addr & (ChipRAMMask &^ 1)
	return binary.BigEndian.Uint16(ram[a : a+2])
}

func writeChip16(ram *[ChipRAMSize]byte, addr uint32, val uint16) {
	a := addr & (ChipRAMMask &^ 1)
	binary.BigEndian.PutUint16(ram[a:a+2], val)
}

// Evaluate all 16 bits in parallel according to 8-bit minterm code LF (MintermLUT[lf])
// Bit index (a<<2)|(b<<1)|c selects bit from lf.
func evalMinterm16(lf uint8, a, b, c uint16) uint16 {
	var out uint16
	if (lf & 0x01) != 0 {
		out |= ^a & ^b & ^c
	}
	if (lf & 0x02) != 0 {
		out |= ^a & ^b & c
	}
	if (lf & 0x04) != 0 {
		out |= ^a & b & ^c
	}
	if (lf & 0x08) != 0 {
		out |= ^a & b & c
	}
	if (lf & 0x10) != 0 {
		out |= a & ^b & ^c
	}
	if (lf & 0x20) != 0 {
		out |= a & ^b & c
	}
	if (lf & 0x40) != 0 {
		out |= a & b & ^c
	}
	if (lf & 0x80) != 0 {
		out |= a & b & c
	}
	return out
}

func (b *Blitter) Execute(ram *[ChipRAMSize]byte, widthWords uint16, heightLines uint16) {
	if (b.BLTCON1 & 0x0001) != 0 {
		b.executeLine(ram, heightLines)
		return
	}

	ash := uint(b.BLTCON0>>12) & 0xF
	bsh := uint(b.BLTCON1>>12) & 0xF
	useA := (b.BLTCON0 & 0x0800) != 0
	useB := (b.BLTCON0 & 0x0400) != 0
	useC := (b.BLTCON0 & 0x0200) != 0
	useD := (b.BLTCON0 & 0x0100) != 0
	lf := b.MintermLUT[uint8(b.BLTCON0&0xFF)]

	efe := (b.BLTCON1 & 0x0010) != 0
	ife := (b.BLTCON1 & 0x0008) != 0
	fci := (b.BLTCON1 & 0x0004) != 0
	desc := (b.BLTCON1 & 0x0002) != 0

	var step int32 = 2
	if desc {
		step = -2
	}

	var prevA uint16
	var prevB uint16
	allZero := true

	for y := uint16(0); y < heightLines; y++ {
		fillCarry := fci
		for x := uint16(0); x < widthWords; x++ {
			if useA {
				b.BLTADAT = readChip16(ram, b.BLTAPT)
				b.BLTAPT = uint32(int32(b.BLTAPT) + step)
			}
			if useB {
				b.BLTBDAT = readChip16(ram, b.BLTBPT)
				b.BLTBPT = uint32(int32(b.BLTBPT) + step)
			}
			if useC {
				b.BLTCDAT = readChip16(ram, b.BLTCPT)
				b.BLTCPT = uint32(int32(b.BLTCPT) + step)
			}

			aRaw := b.BLTADAT
			if x == 0 {
				aRaw &= b.BLTAFWM
			}
			if x == widthWords-1 {
				aRaw &= b.BLTALWM
			}

			var aShifted uint16
			var bShifted uint16
			if desc {
				aShifted = (aRaw << ash) | (prevA >> (16 - ash))
				if ash == 0 {
					aShifted = aRaw
				}
				bShifted = (b.BLTBDAT << bsh) | (prevB >> (16 - bsh))
				if bsh == 0 {
					bShifted = b.BLTBDAT
				}
			} else {
				aShifted = (aRaw >> ash) | (prevA << (16 - ash))
				if ash == 0 {
					aShifted = aRaw
				}
				bShifted = (b.BLTBDAT >> bsh) | (prevB << (16 - bsh))
				if bsh == 0 {
					bShifted = b.BLTBDAT
				}
			}
			prevA = aRaw
			prevB = b.BLTBDAT

			dOut := evalMinterm16(lf, aShifted, bShifted, b.BLTCDAT)

			// Hardware area fill (right-to-left in descending mode, or bit-by-bit carry)
			if ife || efe {
				var filled uint16
				if desc {
					for bit := 0; bit < 16; bit++ {
						inBit := ((dOut >> bit) & 1) != 0
						outBit := fillCarry
						if ife {
							outBit = fillCarry || inBit
						}
						if outBit {
							filled |= 1 << bit
						}
						if inBit {
							fillCarry = !fillCarry
						}
					}
				} else {
					for bit := 15; bit >= 0; bit-- {
						inBit := ((dOut >> bit) & 1) != 0
						outBit := fillCarry
						if ife {
							outBit = fillCarry || inBit
						}
						if outBit {
							filled |= 1 << bit
						}
						if inBit {
							fillCarry = !fillCarry
						}
					}
				}
				dOut = filled
			}

			if dOut != 0 {
				allZero = false
			}
			if useD {
				writeChip16(ram, b.BLTDPT, dOut)
				b.BLTDPT = uint32(int32(b.BLTDPT) + step)
			}
		}

		if useA {
			if desc {
				b.BLTAPT = uint32(int32(b.BLTAPT) - int32(b.BLTAMOD))
			} else {
				b.BLTAPT = uint32(int32(b.BLTAPT) + int32(b.BLTAMOD))
			}
		}
		if useB {
			if desc {
				b.BLTBPT = uint32(int32(b.BLTBPT) - int32(b.BLTBMOD))
			} else {
				b.BLTBPT = uint32(int32(b.BLTBPT) + int32(b.BLTBMOD))
			}
		}
		if useC {
			if desc {
				b.BLTCPT = uint32(int32(b.BLTCPT) - int32(b.BLTCMOD))
			} else {
				b.BLTCPT = uint32(int32(b.BLTCPT) + int32(b.BLTCMOD))
			}
		}
		if useD {
			if desc {
				b.BLTDPT = uint32(int32(b.BLTDPT) - int32(b.BLTDMOD))
			} else {
				b.BLTDPT = uint32(int32(b.BLTDPT) + int32(b.BLTDMOD))
			}
		}
	}

	b.ZeroFlag = allZero
}

// Amiga Bresenham Line Draw Mode (BLTCON1 bit 0 = 1)
func (b *Blitter) executeLine(ram *[ChipRAMSize]byte, length uint16) {
	ash := int32((b.BLTCON0 >> 12) & 0xF)
	bsh := uint((b.BLTCON1 >> 12) & 0xF)
	lf := b.MintermLUT[uint8(b.BLTCON0&0xFF)]
	useC := (b.BLTCON0 & 0x0200) != 0
	useD := (b.BLTCON0 & 0x0100) != 0

	sud := (b.BLTCON1 & 0x0010) != 0
	sul := (b.BLTCON1 & 0x0008) != 0
	aul := (b.BLTCON1 & 0x0004) != 0
	sing := (b.BLTCON1 & 0x0002) != 0
	sign := (b.BLTCON1 & 0x0040) != 0

	allZero := true
	wroteThisRow := false
	errAcc := int32(int16(b.BLTAPT & 0xFFFF))

	for step := uint16(0); step < length; step++ {
		if useC {
			b.BLTCDAT = readChip16(ram, b.BLTCPT)
		}

		// Single-pixel mask in A, rotated texture bit in B
		aMask := uint16(0x8000>>uint(ash)) & b.BLTAFWM
		var bMask uint16
		if ((b.BLTBDAT >> bsh) & 1) != 0 {
			bMask = 0xFFFF
		}
		if sing && wroteThisRow {
			aMask = 0
		}

		dOut := evalMinterm16(lf, aMask, bMask, b.BLTCDAT)
		if dOut != 0 {
			allZero = false
		}
		if useD {
			writeChip16(ram, b.BLTDPT, dOut)
			wroteThisRow = true
		}

		// Advance line error term & coordinates according to octant flags
		if sign {
			errAcc += int32(b.BLTBMOD)
		} else {
			errAcc += int32(b.BLTAMOD)
		}
		prevSign := sign
		sign = errAcc < 0

		// Horizontal / vertical step
		incX := func() {
			ash++
			if ash > 15 {
				ash = 0
				b.BLTCPT += 2
			}
		}
		decX := func() {
			ash--
			if ash < 0 {
				ash = 15
				b.BLTCPT -= 2
			}
		}
		stepY := func() {
			if aul {
				b.BLTCPT = uint32(int32(b.BLTCPT) - int32(b.BLTCMOD))
			} else {
				b.BLTCPT = uint32(int32(b.BLTCPT) + int32(b.BLTCMOD))
			}
			wroteThisRow = false
		}

		if sud {
			// |dy| >= |dx|: always step Y; step X when !prevSign
			stepY()
			if !prevSign {
				if sul {
					decX()
				} else {
					incX()
				}
			}
		} else {
			// |dx| > |dy|: always step X; step Y when !prevSign
			if sul {
				decX()
			} else {
				incX()
			}
			if !prevSign {
				stepY()
			}
		}

		b.BLTDPT = b.BLTCPT
		if bsh == 0 {
			bsh = 15
		} else {
			bsh--
		}
	}

	b.BLTAPT = (b.BLTAPT & 0xFFFF0000) | uint32(uint16(int16(errAcc)))
	b.ZeroFlag = allZero
}
