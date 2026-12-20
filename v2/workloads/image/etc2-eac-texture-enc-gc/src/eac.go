package main

// Official Khronos EAC 16x8 alpha modifier table
var eacModTable = [16][8]int32{
	{-3, -6, -9, -15, 2, 5, 8, 14},
	{-3, -7, -10, -13, 2, 6, 9, 12},
	{-2, -5, -8, -13, 1, 4, 7, 12},
	{-2, -4, -6, -13, 1, 3, 5, 12},
	{-3, -6, -8, -12, 2, 5, 7, 11},
	{-3, -7, -9, -11, 2, 6, 8, 10},
	{-4, -7, -8, -11, 3, 6, 7, 10},
	{-3, -5, -8, -11, 2, 4, 7, 10},
	{-2, -6, -8, -10, 1, 5, 7, 9},
	{-2, -5, -8, -10, 1, 4, 7, 9},
	{-2, -4, -8, -10, 1, 3, 7, 9},
	{-2, -5, -7, -10, 1, 4, 6, 9},
	{-3, -4, -7, -10, 2, 3, 6, 9},
	{-1, -2, -3, -10, 0, 1, 2, 9},
	{-4, -6, -8, -9, 3, 5, 7, 8},
	{-3, -5, -7, -9, 2, 4, 6, 8},
}

// EncodeEACBlock compresses 16 8-bit alpha samples into a 64-bit EAC block.
func EncodeEACBlock(alpha *[16]uint8) (blk [8]byte, bestErr uint32) {
	var minA, maxA int32 = 255, 0
	var sumA int32
	for i := 0; i < 16; i++ {
		v := int32(alpha[i])
		if v < minA {
			minA = v
		}
		if v > maxA {
			maxA = v
		}
		sumA += v
	}

	if minA == maxA {
		blk[0] = uint8(minA)
		blk[1] = 0x0D // multiplier=0, table=13 (mod[4]==0)
		// Selector index 4 in table 13 has offset 0 -> all selectors = 4 (0b100)
		var packed uint64
		for p := 0; p < 16; p++ {
			packed = (packed << 3) | 4
		}
		for b := 0; b < 6; b++ {
			blk[2+b] = uint8((packed >> uint((5-b)*8)) & 0xFF)
		}
		return blk, 0
	}

	baseCand := [3]int32{
		(minA + maxA) >> 1,
		(sumA + 8) >> 4,
		(minA + maxA + ((sumA + 8) >> 4)) / 3,
	}
	span := maxA - minA

	bestErr = 0xFFFFFFFF
	var bestBase, bestMult, bestTab int32
	var bestSel [16]uint8

	for _, base := range baseCand {
		estMult := (span + 14) / 22
		if estMult < 1 {
			estMult = 1
		}
		if estMult > 15 {
			estMult = 15
		}
		for mOff := int32(-2); mOff <= 3; mOff++ {
			mult := estMult + mOff
			if mult < 1 || mult > 15 {
				continue
			}
			for tab := int32(0); tab < 16; tab++ {
				var pal [8]int32
				for k := 0; k < 8; k++ {
					v := base + mult*eacModTable[tab][k]
					if v < 0 {
						v = 0
					}
					if v > 255 {
						v = 255
					}
					pal[k] = v
				}
				var curErr uint32
				var curSel [16]uint8
				for i := 0; i < 16; i++ {
					a := int32(alpha[i])
					pixBest := uint32(0xFFFFFFFF)
					var pixK uint8
					for k := 0; k < 8; k++ {
						d := a - pal[k]
						e := uint32(d * d)
						if e < pixBest {
							pixBest = e
							pixK = uint8(k)
						}
					}
					curErr += pixBest
					curSel[i] = pixK
				}
				if curErr < bestErr {
					bestErr = curErr
					bestBase = base
					bestMult = mult
					bestTab = tab
					bestSel = curSel
				}
			}
		}
	}

	blk[0] = uint8(bestBase)
	blk[1] = uint8((bestMult << 4) | bestTab)

	// Pack 16 x 3-bit selectors in column-major order (MSB first)
	var packed uint64
	for x := 0; x < 4; x++ {
		for y := 0; y < 4; y++ {
			s := bestSel[y*4+x] & 7
			packed = (packed << 3) | uint64(s)
		}
	}
	for b := 0; b < 6; b++ {
		blk[2+b] = uint8((packed >> uint((5-b)*8)) & 0xFF)
	}
	return blk, bestErr
}

// DecodeEACBlock decodes a 64-bit EAC block back to 16 8-bit alpha values.
func DecodeEACBlock(blk [8]byte, out *[16]uint8) {
	base := int32(blk[0])
	mult := int32(blk[1] >> 4)
	tab := int32(blk[1] & 0xF)

	var packed uint64
	for b := 0; b < 6; b++ {
		packed = (packed << 8) | uint64(blk[2+b])
	}

	for p := 0; p < 16; p++ {
		shift := uint((15 - p) * 3)
		sel := (packed >> shift) & 7
		x := p >> 2
		y := p & 3
		v := base + mult*eacModTable[tab][sel]
		if v < 0 {
			v = 0
		}
		if v > 255 {
			v = 255
		}
		out[y*4+x] = uint8(v)
	}
}
