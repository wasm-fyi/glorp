package main

const (
	NumTwist     = 2187  // 3^7
	NumFlip      = 2048  // 2^11
	NumUDSlice   = 495   // C(12, 4)
	NumCP        = 40320 // 8!
	NumUDEP      = 40320 // 8!
	NumSlicePerm = 24    // 4!
)

var (
	// Binomial coefficients C(n, k) for 0 <= n <= 12, 0 <= k <= 4.
	binom [13][5]uint16

	// Phase 1 coordinate move tables.
	TwistMove [NumTwist][NumMoves]uint16
	FlipMove  [NumFlip][NumMoves]uint16
	SliceMove [NumUDSlice][NumMoves]uint16

	// Phase 2 coordinate move tables (10 G1 moves).
	CPMove        [NumCP][NumG1Moves]uint16
	UDEPMove      [NumUDEP][NumG1Moves]uint16
	SlicePermMove [NumSlicePerm][NumG1Moves]uint8
)

func initBinom() {
	for n := 0; n <= 12; n++ {
		binom[n][0] = 1
		for k := 1; k <= 4 && k <= n; k++ {
			binom[n][k] = binom[n-1][k-1] + binom[n-1][k]
		}
	}
}

// --- Phase 1 Coordinates ---

func GetTwist(c CubieCube) uint16 {
	var ret uint16
	for i := 0; i < 7; i++ {
		ret = ret*3 + uint16(c.co[i])
	}
	return ret
}

func SetTwist(twist uint16) CubieCube {
	c := IdentityCube()
	var parity uint8
	for i := 6; i >= 0; i-- {
		v := uint8(twist % 3)
		c.co[i] = v
		parity += v
		twist /= 3
	}
	c.co[7] = (3 - parity%3) % 3
	return c
}

func GetFlip(c CubieCube) uint16 {
	var ret uint16
	for i := 0; i < 11; i++ {
		ret = (ret << 1) | uint16(c.eo[i])
	}
	return ret
}

func SetFlip(flip uint16) CubieCube {
	c := IdentityCube()
	var parity uint8
	for i := 10; i >= 0; i-- {
		v := uint8(flip & 1)
		c.eo[i] = v
		parity ^= v
		flip >>= 1
	}
	c.eo[11] = parity
	return c
}

// GetUDSlice returns 0..494 where 0 corresponds to edges {8,9,10,11} in positions {8,9,10,11}.
func GetUDSlice(c CubieCube) uint16 {
	var s uint16
	k := 4
	for i := 11; i >= 0; i-- {
		if c.ep[i] >= 8 {
			k--
		} else if k > 0 {
			s += binom[i][k-1]
		}
	}
	return s
}

func SetUDSlice(slice uint16) CubieCube {
	c := IdentityCube()
	k := 4
	sliceIdx := uint8(8)
	otherIdx := uint8(0)
	for i := 11; i >= 0; i-- {
		if k > 0 && slice >= binom[i][k-1] {
			slice -= binom[i][k-1]
			c.ep[i] = otherIdx
			otherIdx++
		} else if k > 0 {
			c.ep[i] = sliceIdx
			sliceIdx++
			k--
		} else {
			c.ep[i] = otherIdx
			otherIdx++
		}
	}
	return c
}

// --- Phase 2 Coordinates (Lehmer code for permutations) ---

func encodePerm8(p [8]uint8) uint16 {
	var code uint32
	for i := 0; i < 7; i++ {
		smaller := uint32(0)
		pi := p[i]
		for j := i + 1; j < 8; j++ {
			if p[j] < pi {
				smaller++
			}
		}
		code = (code + smaller) * uint32(7-i)
	}
	return uint16(code)
}

func decodePerm8(code uint16) [8]uint8 {
	var avail = [8]uint8{0, 1, 2, 3, 4, 5, 6, 7}
	var facts = [8]uint16{5040, 720, 120, 24, 6, 2, 1, 1}
	var p [8]uint8
	rem := code
	for i := 0; i < 8; i++ {
		f := facts[i]
		idx := int(rem / f)
		rem %= f
		p[i] = avail[idx]
		for j := idx; j < 7-i; j++ {
			avail[j] = avail[j+1]
		}
	}
	return p
}

func GetCP(c CubieCube) uint16 {
	return encodePerm8(c.cp)
}

func SetCP(code uint16) CubieCube {
	c := IdentityCube()
	c.cp = decodePerm8(code)
	return c
}

func GetUDEP(c CubieCube) uint16 {
	var p [8]uint8
	for i := 0; i < 8; i++ {
		p[i] = c.ep[i]
	}
	return encodePerm8(p)
}

func SetUDEP(code uint16) CubieCube {
	c := IdentityCube()
	p := decodePerm8(code)
	for i := 0; i < 8; i++ {
		c.ep[i] = p[i]
	}
	return c
}

func GetSlicePerm(c CubieCube) uint8 {
	var p [4]uint8
	for i := 0; i < 4; i++ {
		p[i] = c.ep[8+i] - 8
	}
	var code uint8
	for i := 0; i < 3; i++ {
		var smaller uint8
		for j := i + 1; j < 4; j++ {
			if p[j] < p[i] {
				smaller++
			}
		}
		code = (code + smaller) * uint8(3-i)
	}
	return code
}

func SetSlicePerm(code uint8) CubieCube {
	c := IdentityCube()
	avail := [4]uint8{8, 9, 10, 11}
	facts := [4]uint8{6, 2, 1, 1}
	rem := code
	for i := 0; i < 4; i++ {
		f := facts[i]
		idx := int(rem / f)
		rem %= f
		c.ep[8+i] = avail[idx]
		for j := idx; j < 3-i; j++ {
			avail[j] = avail[j+1]
		}
	}
	return c
}

// initMoveTables constructs all Phase 1 and Phase 2 coordinate transition tables.
func initMoveTables() {
	for t := 0; t < NumTwist; t++ {
		c := SetTwist(uint16(t))
		for f := 0; f < 6; f++ {
			cur := c
			for p := 0; p < 3; p++ {
				cur = MultiplyCorners(cur, BasicMoves[f])
				TwistMove[t][f*3+p] = GetTwist(cur)
			}
		}
	}

	for fl := 0; fl < NumFlip; fl++ {
		c := SetFlip(uint16(fl))
		for f := 0; f < 6; f++ {
			cur := c
			for p := 0; p < 3; p++ {
				cur = MultiplyEdges(cur, BasicMoves[f])
				FlipMove[fl][f*3+p] = GetFlip(cur)
			}
		}
	}

	for u := 0; u < NumUDSlice; u++ {
		c := SetUDSlice(uint16(u))
		for f := 0; f < 6; f++ {
			cur := c
			for p := 0; p < 3; p++ {
				cur = MultiplyEdges(cur, BasicMoves[f])
				SliceMove[u][f*3+p] = GetUDSlice(cur)
			}
		}
	}

	for cp := 0; cp < NumCP; cp++ {
		c := SetCP(uint16(cp))
		for gm := 0; gm < NumG1Moves; gm++ {
			m := G1MoveToHTM[gm]
			CPMove[cp][gm] = GetCP(MultiplyCorners(c, MoveCubes[m]))
		}
	}

	for ep := 0; ep < NumUDEP; ep++ {
		c := SetUDEP(uint16(ep))
		for gm := 0; gm < NumG1Moves; gm++ {
			m := G1MoveToHTM[gm]
			UDEPMove[ep][gm] = GetUDEP(MultiplyEdges(c, MoveCubes[m]))
		}
	}

	for sp := 0; sp < NumSlicePerm; sp++ {
		c := SetSlicePerm(uint8(sp))
		for gm := 0; gm < NumG1Moves; gm++ {
			m := G1MoveToHTM[gm]
			SlicePermMove[sp][gm] = GetSlicePerm(MultiplyEdges(c, MoveCubes[m]))
		}
	}
}
