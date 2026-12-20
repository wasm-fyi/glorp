package main

import (
	"encoding/binary"
	"hash/fnv"
)

var (
	tablesBuilt bool
	tableDigest uint64
	solver      KociembaSolver
)

func xorshift64(state *uint64) uint64 {
	x := *state
	x ^= x << 13
	x ^= x >> 7
	x ^= x << 17
	*state = x
	return x
}

// verifyAlgebra checks group axioms on MoveCubes and SymCube.
func verifyAlgebra() bool {
	// Sexy move (R U R' U')^6 == identity
	sexy := []uint8{3, 0, 5, 2} // R, U, R', U'
	c := IdentityCube()
	for i := 0; i < 6; i++ {
		c = ApplyMoves(c, sexy)
	}
	if !c.IsSolved() {
		return false
	}
	// (R U)^105 == identity
	ru := []uint8{3, 0}
	c = IdentityCube()
	for i := 0; i < 105; i++ {
		c = ApplyMoves(c, ru)
	}
	if !c.IsSolved() {
		return false
	}
	// Verify facelets of solved cube
	f := IdentityCube().ToFacelets()
	for i := 0; i < 54; i++ {
		if f[i] != uint8(i/9) {
			return false
		}
	}
	return true
}

func makeSuperflip() CubieCube {
	c := IdentityCube()
	for i := 0; i < NumEdges; i++ {
		c.eo[i] = 1
	}
	return c
}

func makeRandomScramble(seed uint64, length int) CubieCube {
	c := IdentityCube()
	state := seed
	lastFace := -1
	for i := 0; i < length; i++ {
		var f int
		for {
			f = int(xorshift64(&state) % 6)
			if !skipFace(f, lastFace) {
				break
			}
		}
		p := int(xorshift64(&state) % 3)
		m := uint8(f*3 + p)
		c = Multiply(c, MoveCubes[m])
		lastFace = f
	}
	return c
}

// Standard named pattern scrambles in HTM move indices:
// U=0,U2=1,U'=2, R=3,R2=4,R'=5, F=6,F2=7,F'=8, D=9,D2=10,D'=11, L=12,L2=13,L'=14, B=15,B2=16,B'=17
var (
	// Cube in a Cube in a Cube: U' L' U' F' R2 B' R F U B2 U B' L U' F U R F'
	patternCubeInCube = []uint8{2, 14, 2, 8, 4, 17, 3, 6, 0, 16, 0, 17, 12, 2, 6, 0, 3, 8}
	// Anaconda: L U B' U' R L' B R' F B' D R D' F'
	patternAnaconda = []uint8{12, 0, 17, 2, 3, 14, 15, 5, 6, 17, 9, 3, 11, 8}
	// Six-T / Cross-Cube: F2 R2 B2 F' U L2 U' F' D2 B' U2 R2 L' D'
	patternCross = []uint8{7, 4, 16, 8, 0, 13, 2, 8, 10, 17, 1, 4, 14, 11}
	// Twisted Peaks: F B' U F U F U L B L2 B' U F' L U L' B
	patternTwistedPeaks = []uint8{6, 17, 0, 6, 0, 6, 0, 12, 15, 13, 17, 0, 8, 12, 0, 14, 15}
)

func ensureTables() uint64 {
	if tablesBuilt {
		return tableDigest
	}
	initMoveCubes()
	initBinom()
	if !initSymmetries() || !verifyAlgebra() {
		return 0
	}
	initMoveTables()
	initSymTables()
	c1, c2, c3, c4, c5 := initPruningTables()

	h := fnv.New64a()
	var buf [8]byte
	vals := [9]uint64{
		uint64(NumTwistClasses),
		uint64(NumSliceClasses),
		uint64(NumCPClasses),
		uint64(NumUDEPClasses),
		uint64(c1),
		uint64(c2),
		uint64(c3),
		uint64(c4),
		uint64(c5),
	}
	for _, v := range vals {
		binary.LittleEndian.PutUint64(buf[:], v)
		_, _ = h.Write(buf[:])
	}
	tableDigest = h.Sum64()
	tablesBuilt = true
	return tableDigest
}

//go:wasmexport benchmark
func benchmark() uint64 {
	td := ensureTables()
	if td == 0 {
		return 0xDEAD0001
	}

	h := fnv.New64a()
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], td)
	_, _ = h.Write(buf[:])

	// Build 12 diverse test scrambles: 5 famous patterns + 7 deep 25-move random scrambles.
	var scrambles [12]CubieCube
	scrambles[0] = makeSuperflip()
	scrambles[1] = ApplyMoves(IdentityCube(), patternCubeInCube)
	scrambles[2] = ApplyMoves(IdentityCube(), patternAnaconda)
	scrambles[3] = ApplyMoves(IdentityCube(), patternCross)
	scrambles[4] = ApplyMoves(IdentityCube(), patternTwistedPeaks)

	seeds := [7]uint64{
		0x9E3779B97F4A7C15,
		0xD1B54A32D192ED03,
		0x94D049BB133111EB,
		0xBF58476D1CE4E5B9,
		0x3C79AC492BA7B653,
		0x1C69B3F74AC4AE35,
		0xCAFEBABE12345679,
	}
	for i := 0; i < 7; i++ {
		scrambles[5+i] = makeRandomScramble(seeds[i], 25+i*3)
	}

	var totalMoves uint64
	var totalNodes uint64

	for idx := 0; idx < len(scrambles); idx++ {
		cube := scrambles[idx]
		if !cube.IsValidSolvable() {
			return 0xDEAD0002 | uint64(idx)
		}

		// Target <= 20 moves (God's number!) with generous node budget for fast near-optimal solutions.
		sol, n1, n2 := solver.Solve(cube, 20, 40000)
		if sol == nil {
			return 0xDEAD0003 | uint64(idx)
		}

		// Independently verify solution on both cubie group and 54-facelet sticker model.
		solved := ApplyMoves(cube, sol)
		if !solved.IsSolved() {
			return 0xDEAD0004 | uint64(idx)
		}
		facelets := solved.ToFacelets()
		for fi := 0; fi < 54; fi++ {
			if facelets[fi] != uint8(fi/9) {
				return 0xDEAD0005 | uint64(idx)
			}
		}

		// Verify no redundant consecutive same-face moves in solution.
		for k := 1; k < len(sol); k++ {
			if sol[k]/3 == sol[k-1]/3 {
				return 0xDEAD0006 | uint64(idx)
			}
		}

		totalMoves += uint64(len(sol))
		totalNodes += n1 + n2

		binary.LittleEndian.PutUint64(buf[:], uint64(idx)<<32|uint64(len(sol)))
		_, _ = h.Write(buf[:])
		_, _ = h.Write(sol)
	}

	binary.LittleEndian.PutUint64(buf[:], totalMoves)
	_, _ = h.Write(buf[:])
	binary.LittleEndian.PutUint64(buf[:], totalNodes)
	_, _ = h.Write(buf[:])

	return h.Sum64()
}

func main() {}
