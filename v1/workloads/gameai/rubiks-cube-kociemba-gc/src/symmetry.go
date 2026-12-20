package main

// 16 UD-axis preserving symmetries (D4h subgroup): S_F2^a * S_U4^b * S_LR2^c.
const (
	NumSyms = 16

	MaxTwistClasses = 180  // exact count is 168
	MaxSliceClasses = 48   // exact count is 40
	MaxCPClasses    = 2800 // exact count is 2768
	MaxUDEPClasses  = 2800 // exact count is 2768
)

var (
	symF2 = CubieCube{
		cp: [8]uint8{5, 4, 7, 6, 1, 0, 3, 2},
		co: [8]uint8{0, 0, 0, 0, 0, 0, 0, 0},
		ep: [12]uint8{6, 5, 4, 7, 2, 1, 0, 3, 9, 8, 11, 10},
		eo: [12]uint8{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
	}
	symU4 = CubieCube{
		cp: [8]uint8{3, 0, 1, 2, 7, 4, 5, 6},
		co: [8]uint8{0, 0, 0, 0, 0, 0, 0, 0},
		ep: [12]uint8{3, 0, 1, 2, 7, 4, 5, 6, 11, 8, 9, 10},
		eo: [12]uint8{0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1},
	}
	symLR2 = CubieCube{
		cp: [8]uint8{1, 0, 3, 2, 5, 4, 7, 6},
		co: [8]uint8{3, 3, 3, 3, 3, 3, 3, 3},
		ep: [12]uint8{2, 1, 0, 3, 6, 5, 4, 7, 9, 8, 11, 10},
		eo: [12]uint8{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
	}
)

var (
	SymCube    [NumSyms]CubieCube
	SymCubeInv [NumSyms]CubieCube
	SymInv     [NumSyms]uint8
	SymMult    [NumSyms][NumSyms]uint8
	SymMove    [NumSyms][NumMoves]uint8

	// Coordinate conjugation tables: coordConj[coord][s] = coord(Sym[s] * cube * Sym[s]^-1)
	TwistConj     [NumTwist][NumSyms]uint16
	FlipConj      [NumFlip][NumSyms]uint16
	SliceConj     [NumUDSlice][NumSyms]uint16
	SlicePermConj [NumSlicePerm][NumSyms]uint8

	// Equivalence class tables:
	// For coordinate x: Sym[sym[x]] * rep[class[x]] * Sym[sym[x]]^-1 = x
	// Equivalently: Sym[SymInv[sym[x]]] * x * Sym[sym[x]] = rep[class[x]].
	// We store invSym = SymInv[s] directly so lookup uses conj[other][invSym]!
	NumTwistClasses  int
	TwistClass       [NumTwist]uint16
	TwistClassInvSym [NumTwist]uint8
	TwistRep         [MaxTwistClasses]uint16
	TwistSelfSym     [MaxTwistClasses]uint16

	NumSliceClasses  int
	SliceClass       [NumUDSlice]uint16
	SliceClassInvSym [NumUDSlice]uint8
	SliceRep         [MaxSliceClasses]uint16
	SliceSelfSym     [MaxSliceClasses]uint16

	NumCPClasses  int
	CPClass       [NumCP]uint16
	CPClassInvSym [NumCP]uint8
	CPRep         [MaxCPClasses]uint16
	CPSelfSym     [MaxCPClasses]uint16

	NumUDEPClasses  int
	UDEPClass       [NumUDEP]uint16
	UDEPClassInvSym [NumUDEP]uint8
	UDEPRep         [MaxUDEPClasses]uint16
	UDEPSelfSym     [MaxUDEPClasses]uint16
)

func initSymmetries() bool {
	idx := 0
	c := IdentityCube()
	for a := 0; a < 2; a++ {
		for b := 0; b < 4; b++ {
			for d := 0; d < 2; d++ {
				SymCube[idx] = c
				SymCubeInv[idx] = Inverse(c)
				idx++
				c = Multiply(c, symLR2)
			}
			c = Multiply(c, symU4)
		}
		c = Multiply(c, symF2)
	}

	// Verify group closure & build multiplication / inverse tables.
	for i := 0; i < NumSyms; i++ {
		foundInv := false
		for j := 0; j < NumSyms; j++ {
			prod := Multiply(SymCube[i], SymCube[j])
			matched := -1
			for k := 0; k < NumSyms; k++ {
				if prod.Equal(SymCube[k]) {
					matched = k
					break
				}
			}
			if matched < 0 {
				return false
			}
			SymMult[i][j] = uint8(matched)
			if matched == 0 {
				SymInv[i] = uint8(j)
				foundInv = true
			}
		}
		if !foundInv {
			return false
		}
	}

	// Verify move conjugation: Sym[s] * Move[m] * Sym[s]^-1 must be an exact move.
	for s := 0; s < NumSyms; s++ {
		for m := 0; m < NumMoves; m++ {
			conj := Multiply(Multiply(SymCube[s], MoveCubes[m]), SymCubeInv[s])
			matched := -1
			for m2 := 0; m2 < NumMoves; m2++ {
				if conj.Equal(MoveCubes[m2]) {
					matched = m2
					break
				}
			}
			if matched < 0 {
				return false
			}
			SymMove[s][m] = uint8(matched)
		}
	}
	return true
}

func conjugateCube(c CubieCube, s int) CubieCube {
	return Multiply(Multiply(SymCube[s], c), SymCubeInv[s])
}

func conjugateCorners(c CubieCube, s int) CubieCube {
	return MultiplyCorners(MultiplyCorners(SymCube[s], c), SymCubeInv[s])
}

func conjugateEdges(c CubieCube, s int) CubieCube {
	return MultiplyEdges(MultiplyEdges(SymCube[s], c), SymCubeInv[s])
}

func initSymTables() {
	// 1. Coordinate conjugation tables for Twist, Flip, UDSlice, SlicePerm.
	for t := 0; t < NumTwist; t++ {
		c := SetTwist(uint16(t))
		for s := 0; s < NumSyms; s++ {
			cc := conjugateCorners(c, s)
			TwistConj[t][s] = GetTwist(cc)
		}
	}
	for f := 0; f < NumFlip; f++ {
		c := SetFlip(uint16(f))
		for s := 0; s < NumSyms; s++ {
			cc := conjugateEdges(c, s)
			FlipConj[f][s] = GetFlip(cc)
		}
	}
	for u := 0; u < NumUDSlice; u++ {
		c := SetUDSlice(uint16(u))
		for s := 0; s < NumSyms; s++ {
			cc := conjugateEdges(c, s)
			SliceConj[u][s] = GetUDSlice(cc)
		}
	}
	for p := 0; p < NumSlicePerm; p++ {
		c := SetSlicePerm(uint8(p))
		for s := 0; s < NumSyms; s++ {
			cc := conjugateEdges(c, s)
			SlicePermConj[p][s] = GetSlicePerm(cc)
		}
	}

	// 2. Twist equivalence classes under 16 UD symmetries.
	for i := range TwistClass {
		TwistClass[i] = 0xFFFF
	}
	NumTwistClasses = 0
	for t := 0; t < NumTwist; t++ {
		if TwistClass[t] != 0xFFFF {
			continue
		}
		cls := uint16(NumTwistClasses)
		TwistRep[cls] = uint16(t)
		var selfMask uint16
		for s := 0; s < NumSyms; s++ {
			ct := TwistConj[t][s]
			if ct == uint16(t) {
				selfMask |= 1 << uint(s)
			}
			if TwistClass[ct] == 0xFFFF {
				TwistClass[ct] = cls
				// Sym[s] * rep * Sym[s]^-1 = ct  =>  Sym[SymInv[s]] * ct * Sym[s] = rep
				TwistClassInvSym[ct] = SymInv[s]
			}
		}
		TwistSelfSym[cls] = selfMask
		NumTwistClasses++
	}

	// 3. UDSlice equivalence classes under 16 UD symmetries.
	for i := range SliceClass {
		SliceClass[i] = 0xFFFF
	}
	NumSliceClasses = 0
	for u := 0; u < NumUDSlice; u++ {
		if SliceClass[u] != 0xFFFF {
			continue
		}
		cls := uint16(NumSliceClasses)
		SliceRep[cls] = uint16(u)
		var selfMask uint16
		for s := 0; s < NumSyms; s++ {
			cu := SliceConj[u][s]
			if cu == uint16(u) {
				selfMask |= 1 << uint(s)
			}
			if SliceClass[cu] == 0xFFFF {
				SliceClass[cu] = cls
				SliceClassInvSym[cu] = SymInv[s]
			}
		}
		SliceSelfSym[cls] = selfMask
		NumSliceClasses++
	}

	// 4. CP (corner permutation) equivalence classes under 16 UD symmetries.
	for i := range CPClass {
		CPClass[i] = 0xFFFF
	}
	NumCPClasses = 0
	for p := 0; p < NumCP; p++ {
		if CPClass[p] != 0xFFFF {
			continue
		}
		cls := uint16(NumCPClasses)
		CPRep[cls] = uint16(p)
		c := SetCP(uint16(p))
		var selfMask uint16
		for s := 0; s < NumSyms; s++ {
			cc := conjugateCorners(c, s)
			cp2 := GetCP(cc)
			if cp2 == uint16(p) {
				selfMask |= 1 << uint(s)
			}
			if CPClass[cp2] == 0xFFFF {
				CPClass[cp2] = cls
				CPClassInvSym[cp2] = SymInv[s]
			}
		}
		CPSelfSym[cls] = selfMask
		NumCPClasses++
	}

	// 5. UDEP (U/D edge permutation) equivalence classes under 16 UD symmetries.
	for i := range UDEPClass {
		UDEPClass[i] = 0xFFFF
	}
	NumUDEPClasses = 0
	for p := 0; p < NumUDEP; p++ {
		if UDEPClass[p] != 0xFFFF {
			continue
		}
		cls := uint16(NumUDEPClasses)
		UDEPRep[cls] = uint16(p)
		c := SetUDEP(uint16(p))
		var selfMask uint16
		for s := 0; s < NumSyms; s++ {
			cc := conjugateEdges(c, s)
			ep2 := GetUDEP(cc)
			if ep2 == uint16(p) {
				selfMask |= 1 << uint(s)
			}
			if UDEPClass[ep2] == 0xFFFF {
				UDEPClass[ep2] = cls
				UDEPClassInvSym[ep2] = SymInv[s]
			}
		}
		UDEPSelfSym[cls] = selfMask
		NumUDEPClasses++
	}
}
