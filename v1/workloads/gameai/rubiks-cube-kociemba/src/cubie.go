package main

// Corner indices: 0:URF, 1:UFL, 2:ULB, 3:UBR, 4:DFR, 5:DLF, 6:DBL, 7:DRB
// Edge indices:   0:UR, 1:UF, 2:UL, 3:UB, 4:DR, 5:DF, 6:DL, 7:DB, 8:FR, 9:FL, 10:BL, 11:BR

const (
	NumCorners = 8
	NumEdges   = 12
	NumMoves   = 18
	NumG1Moves = 10
)

// Move indices (face*3 + power, power: 0=CW, 1=180, 2=CCW):
// 0..2: U, U2, U'   | 3..5: R, R2, R'  | 6..8: F, F2, F'
// 9..11: D, D2, D'  | 12..14: L, L2, L' | 15..17: B, B2, B'

// G1MoveToHTM maps the 10 Phase-2 (G1) move indices to the 18 HTM move indices.
var G1MoveToHTM = [NumG1Moves]uint8{
	0, 1, 2, // U, U2, U'
	4,        // R2
	7,        // F2
	9, 10, 11, // D, D2, D'
	13, // L2
	16, // B2
}

// HTMToG1Move maps an HTM move to its G1 index, or 255 if not in G1.
var HTMToG1Move = [NumMoves]uint8{
	0, 1, 2,
	255, 3, 255,
	255, 4, 255,
	5, 6, 7,
	255, 8, 255,
	255, 9, 255,
}

// CubieCube represents a 3x3x3 Rubik's Cube (or symmetry) in cubie coordinates.
// Corner orientation values 0..2 denote pure rotations; 3..5 denote reflections (D3).
type CubieCube struct {
	cp [NumCorners]uint8
	co [NumCorners]uint8
	ep [NumEdges]uint8
	eo [NumEdges]uint8
}

func IdentityCube() CubieCube {
	return CubieCube{
		cp: [NumCorners]uint8{0, 1, 2, 3, 4, 5, 6, 7},
		co: [NumCorners]uint8{0, 0, 0, 0, 0, 0, 0, 0},
		ep: [NumEdges]uint8{0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11},
		eo: [NumEdges]uint8{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
	}
}

func (c CubieCube) IsSolved() bool {
	for i := 0; i < NumCorners; i++ {
		if c.cp[i] != uint8(i) || c.co[i] != 0 {
			return false
		}
	}
	for i := 0; i < NumEdges; i++ {
		if c.ep[i] != uint8(i) || c.eo[i] != 0 {
			return false
		}
	}
	return true
}

func (c CubieCube) Equal(other CubieCube) bool {
	return c.cp == other.cp && c.co == other.co && c.ep == other.ep && c.eo == other.eo
}

// Multiply returns a * b (exact associative product in the D3-extended cube group).
func Multiply(a, b CubieCube) CubieCube {
	var res CubieCube
	for i := 0; i < NumCorners; i++ {
		src := b.cp[i]
		res.cp[i] = a.cp[src]
		oriA := a.co[src]
		oriB := b.co[i]
		var ori uint8
		if oriA < 3 && oriB < 3 {
			ori = oriA + oriB
			if ori >= 3 {
				ori -= 3
			}
		} else if oriA < 3 && oriB >= 3 {
			ori = oriA + oriB
			if ori >= 6 {
				ori -= 3
			}
		} else if oriA >= 3 && oriB < 3 {
			if oriA < oriB+3 {
				ori = oriA + 3 - oriB
			} else {
				ori = oriA - oriB
			}
		} else {
			if oriA < oriB {
				ori = oriA + 3 - oriB
			} else {
				ori = oriA - oriB
			}
		}
		res.co[i] = ori
	}
	for i := 0; i < NumEdges; i++ {
		src := b.ep[i]
		res.ep[i] = a.ep[src]
		res.eo[i] = a.eo[src] ^ b.eo[i]
	}
	return res
}

// MultiplyCorners computes only the corner product a * b.
func MultiplyCorners(a, b CubieCube) CubieCube {
	var res CubieCube
	for i := 0; i < NumCorners; i++ {
		src := b.cp[i]
		res.cp[i] = a.cp[src]
		oriA := a.co[src]
		oriB := b.co[i]
		var ori uint8
		if oriA < 3 && oriB < 3 {
			ori = oriA + oriB
			if ori >= 3 {
				ori -= 3
			}
		} else if oriA < 3 && oriB >= 3 {
			ori = oriA + oriB
			if ori >= 6 {
				ori -= 3
			}
		} else if oriA >= 3 && oriB < 3 {
			if oriA < oriB+3 {
				ori = oriA + 3 - oriB
			} else {
				ori = oriA - oriB
			}
		} else {
			if oriA < oriB {
				ori = oriA + 3 - oriB
			} else {
				ori = oriA - oriB
			}
		}
		res.co[i] = ori
	}
	return res
}

// MultiplyEdges computes only the edge product a * b.
func MultiplyEdges(a, b CubieCube) CubieCube {
	var res CubieCube
	for i := 0; i < NumEdges; i++ {
		src := b.ep[i]
		res.ep[i] = a.ep[src]
		res.eo[i] = a.eo[src] ^ b.eo[i]
	}
	return res
}

// Inverse returns c^-1 (supports both pure cube states and reflection symmetries).
func Inverse(c CubieCube) CubieCube {
	var inv CubieCube
	for i := 0; i < NumCorners; i++ {
		dst := c.cp[i]
		inv.cp[dst] = uint8(i)
		ori := c.co[i]
		if ori >= 3 {
			// Reflection in D3 is self-inverse: (1, r) * (1, r) = (0, 0).
			inv.co[dst] = ori
		} else if ori == 0 {
			inv.co[dst] = 0
		} else {
			inv.co[dst] = 3 - ori
		}
	}
	for i := 0; i < NumEdges; i++ {
		dst := c.ep[i]
		inv.ep[dst] = uint8(i)
		inv.eo[dst] = c.eo[i]
	}
	return inv
}

// CornerParity returns 0 for even corner permutation, 1 for odd.
func (c CubieCube) CornerParity() uint8 {
	var s uint8
	for i := NumCorners - 1; i >= 1; i-- {
		for j := i - 1; j >= 0; j-- {
			if c.cp[j] > c.cp[i] {
				s ^= 1
			}
		}
	}
	return s
}

// EdgeParity returns 0 for even edge permutation, 1 for odd.
func (c CubieCube) EdgeParity() uint8 {
	var s uint8
	for i := NumEdges - 1; i >= 1; i-- {
		for j := i - 1; j >= 0; j-- {
			if c.ep[j] > c.ep[i] {
				s ^= 1
			}
		}
	}
	return s
}

// IsValidSolvable checks standard Rubik's cube solvability invariants.
func (c CubieCube) IsValidSolvable() bool {
	var cSeen [NumCorners]bool
	var coSum uint8
	for i := 0; i < NumCorners; i++ {
		if c.cp[i] >= NumCorners || cSeen[c.cp[i]] || c.co[i] >= 3 {
			return false
		}
		cSeen[c.cp[i]] = true
		coSum += c.co[i]
	}
	if coSum%3 != 0 {
		return false
	}
	var eSeen [NumEdges]bool
	var eoSum uint8
	for i := 0; i < NumEdges; i++ {
		if c.ep[i] >= NumEdges || eSeen[c.ep[i]] || c.eo[i] >= 2 {
			return false
		}
		eSeen[c.ep[i]] = true
		eoSum ^= c.eo[i]
	}
	if eoSum != 0 {
		return false
	}
	return c.CornerParity() == c.EdgeParity()
}

// Facelet mapping for independent 54-sticker verification.
// Face indices: 0=U (0..8), 1=R (9..17), 2=F (18..26), 3=D (27..35), 4=L (36..44), 5=B (45..53).
var cornerFacelets = [8][3]uint8{
	{8, 9, 20},   // URF: U9, R1, F3
	{6, 18, 38},  // UFL: U7, F1, L3
	{0, 36, 47},  // ULB: U1, L1, B3
	{2, 45, 11},  // UBR: U3, B1, R3
	{29, 26, 15}, // DFR: D3, F9, R7
	{27, 44, 24}, // DLF: D1, L9, F7
	{33, 53, 42}, // DBL: D7, B9, L7
	{35, 17, 51}, // DRB: D9, R9, B7
}

var edgeFacelets = [12][2]uint8{
	{5, 10},  // UR: U6, R2
	{7, 19},  // UF: U8, F2
	{3, 37},  // UL: U4, L2
	{1, 46},  // UB: U2, B2
	{32, 16}, // DR: D6, R8
	{28, 25}, // DF: D2, F8
	{30, 43}, // DL: D4, L8
	{34, 52}, // DB: D8, B8
	{23, 12}, // FR: F6, R4
	{21, 41}, // FL: F4, L6
	{50, 39}, // BL: B6, L4
	{48, 14}, // BR: B4, R6
}

// ToFacelets renders the cubie state to a 54-sticker array (values 0..5).
func (c CubieCube) ToFacelets() [54]uint8 {
	var f [54]uint8
	for face := uint8(0); face < 6; face++ {
		f[face*9+4] = face
	}
	for i := 0; i < NumCorners; i++ {
		piece := c.cp[i]
		ori := c.co[i]
		for k := 0; k < 3; k++ {
			col := cornerFacelets[piece][k] / 9
			pos := cornerFacelets[i][(k+int(ori))%3]
			f[pos] = col
		}
	}
	for i := 0; i < NumEdges; i++ {
		piece := c.ep[i]
		ori := c.eo[i]
		for k := 0; k < 2; k++ {
			col := edgeFacelets[piece][k] / 9
			pos := edgeFacelets[i][(k+int(ori))&1]
			f[pos] = col
		}
	}
	return f
}

// BasicMoves holds the 6 quarter-turn generators U, R, F, D, L, B.
var BasicMoves = [6]CubieCube{
	// 0: U
	{
		cp: [8]uint8{3, 0, 1, 2, 4, 5, 6, 7},
		co: [8]uint8{0, 0, 0, 0, 0, 0, 0, 0},
		ep: [12]uint8{3, 0, 1, 2, 4, 5, 6, 7, 8, 9, 10, 11},
		eo: [12]uint8{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
	},
	// 1: R
	{
		cp: [8]uint8{4, 1, 2, 0, 7, 5, 6, 3},
		co: [8]uint8{2, 0, 0, 1, 1, 0, 0, 2},
		ep: [12]uint8{8, 1, 2, 3, 11, 5, 6, 7, 4, 9, 10, 0},
		eo: [12]uint8{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
	},
	// 2: F
	{
		cp: [8]uint8{1, 5, 2, 3, 0, 4, 6, 7},
		co: [8]uint8{1, 2, 0, 0, 2, 1, 0, 0},
		ep: [12]uint8{0, 9, 2, 3, 4, 8, 6, 7, 1, 5, 10, 11},
		eo: [12]uint8{0, 1, 0, 0, 0, 1, 0, 0, 1, 1, 0, 0},
	},
	// 3: D
	{
		cp: [8]uint8{0, 1, 2, 3, 5, 6, 7, 4},
		co: [8]uint8{0, 0, 0, 0, 0, 0, 0, 0},
		ep: [12]uint8{0, 1, 2, 3, 5, 6, 7, 4, 8, 9, 10, 11},
		eo: [12]uint8{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
	},
	// 4: L
	{
		cp: [8]uint8{0, 2, 6, 3, 4, 1, 5, 7},
		co: [8]uint8{0, 1, 2, 0, 0, 2, 1, 0},
		ep: [12]uint8{0, 1, 10, 3, 4, 5, 9, 7, 8, 2, 6, 11},
		eo: [12]uint8{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
	},
	// 5: B
	{
		cp: [8]uint8{0, 1, 3, 7, 4, 5, 2, 6},
		co: [8]uint8{0, 0, 1, 2, 0, 0, 2, 1},
		ep: [12]uint8{0, 1, 2, 11, 4, 5, 6, 10, 8, 9, 3, 7},
		eo: [12]uint8{0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 1, 1},
	},
}

// MoveCubes stores all 18 HTM move cubes (face*3 + 0/1/2).
var MoveCubes [NumMoves]CubieCube

func initMoveCubes() {
	for f := 0; f < 6; f++ {
		c := IdentityCube()
		for p := 0; p < 3; p++ {
			c = Multiply(c, BasicMoves[f])
			MoveCubes[f*3+p] = c
		}
	}
}

// ApplyMoves applies a sequence of HTM move indices to c.
func ApplyMoves(c CubieCube, moves []uint8) CubieCube {
	for _, m := range moves {
		c = Multiply(c, MoveCubes[m])
	}
	return c
}
