package main

import (
	"encoding/binary"
	"hash/crc32"
	"math"
)

var gSerialBuf [NumCases*32 + 16]byte

//go:wasmexport benchmark
func benchmark() uint32 {
	initScene()
	// Bulk-memory copy of test cases into working slice
	copy(gCasesWork[:], gCases[:])

	// Self-checks:
	// 1. Exact analytical box sweep must hit at lambda = 0.5 with normal (-1, 0, 0)
	r0 := SweepHullsGJK(
		&gHulls[gCasesWork[0].HullA], gCasesWork[0].PoseA, gCasesWork[0].DeltaA,
		&gHulls[gCasesWork[0].HullB], gCasesWork[0].PoseB, gCasesWork[0].DeltaB,
	)
	if !r0.Hit || math.Abs(r0.Lambda-0.5) > 1e-4 || math.Abs(r0.Normal.X+1.0) > 1e-3 {
		return 0xDEAD0001
	}

	// 2. Parallel miss must return Hit == false
	r1 := SweepHullsGJK(
		&gHulls[gCasesWork[1].HullA], gCasesWork[1].PoseA, gCasesWork[1].DeltaA,
		&gHulls[gCasesWork[1].HullB], gCasesWork[1].PoseB, gCasesWork[1].DeltaB,
	)
	if r1.Hit {
		return 0xDEAD0002
	}

	// 3. Initial overlap must return Hit == true, Lambda == 0
	r2 := SweepHullsGJK(
		&gHulls[gCasesWork[2].HullA], gCasesWork[2].PoseA, gCasesWork[2].DeltaA,
		&gHulls[gCasesWork[2].HullB], gCasesWork[2].PoseB, gCasesWork[2].DeltaB,
	)
	if !r2.Hit || r2.Lambda > 1e-6 {
		return 0xDEAD0003
	}

	// Run 3 sweep passes with trajectory refinement for misses
	totalHits := uint32(0)
	totalIters := uint32(0)
	for pass := 0; pass < 3; pass++ {
		for i := 0; i < NumCases; i++ {
			c := &gCasesWork[i]
			res := SweepHullsGJK(&gHulls[c.HullA], c.PoseA, c.DeltaA, &gHulls[c.HullB], c.PoseB, c.DeltaB)
			gResults[i] = res
			if res.Hit {
				totalHits++
				// Slide along contact tangent for next pass
				vn := c.DeltaA.Dot(res.Normal)
				c.DeltaA = c.DeltaA.Sub(res.Normal.Mul(1.4 * vn))
			} else {
				// Nudge closer toward B for next pass
				c.PoseA.Pos.Y *= 0.6
			}
			totalIters += uint32(res.Iters)
		}
	}

	// Serialize final pass results into little-endian bytes and compute IEEE CRC-32
	pos := 0
	binary.LittleEndian.PutUint32(gSerialBuf[pos:], totalHits)
	pos += 4
	binary.LittleEndian.PutUint32(gSerialBuf[pos:], totalIters)
	pos += 4
	for i := 0; i < NumCases; i++ {
		r := gResults[i]
		hitFlag := uint32(0)
		if r.Hit {
			hitFlag = 1
		}
		binary.LittleEndian.PutUint32(gSerialBuf[pos:], hitFlag)
		binary.LittleEndian.PutUint32(gSerialBuf[pos+4:], uint32(int32(math.Round(r.Lambda*100000.0))))
		binary.LittleEndian.PutUint32(gSerialBuf[pos+8:], uint32(int32(math.Round(r.Normal.X*10000.0))))
		binary.LittleEndian.PutUint32(gSerialBuf[pos+12:], uint32(int32(math.Round(r.Normal.Y*10000.0))))
		binary.LittleEndian.PutUint32(gSerialBuf[pos+16:], uint32(int32(math.Round(r.Normal.Z*10000.0))))
		binary.LittleEndian.PutUint32(gSerialBuf[pos+20:], uint32(int32(math.Round(r.PointA.X*10000.0))))
		pos += 24
	}

	return crc32.ChecksumIEEE(gSerialBuf[:pos])
}

func main() {}
