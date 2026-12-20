package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
)

var (
	gMat    CSRMatrix
	gWs     GMRESWorkspace
	gB      [maxN]float64
	gX      [maxN]float64
	gXTrue  [maxN]float64
	gHasher = fnv.New64a()
	gBuf8   [8]byte
)

func hashUint64(v uint64) {
	binary.LittleEndian.PutUint64(gBuf8[:], v)
	_, _ = gHasher.Write(gBuf8[:])
}

func runAndCheckCase(restartM, maxIters int, tol float64, usePrecond bool, tag uint64) uint64 {
	n := gMat.N
	zeroVec(gX[:n], n)
	stats := SolveGMRES(&gWs, &gMat, gB[:n], gX[:n], restartM, maxIters, tol, usePrecond)
	if !stats.Converged {
		return 0xDEAD0000 | tag
	}
	if stats.RelRes > tol*10.0 {
		return 0xDEAD1000 | tag
	}
	if stats.MaxOrthoDefect > 1e-9 {
		return 0xDEAD2000 | tag
	}

	maxErr := 0.0
	for i := 0; i < n; i++ {
		d := math.Abs(gX[i] - gXTrue[i])
		if d > maxErr {
			maxErr = d
		}
	}
	if maxErr > 1e-5 {
		return 0xDEAD3000 | tag
	}

	hashUint64(uint64(n))
	hashUint64(uint64(gMat.NNZ))
	hashUint64(uint64(stats.Restarts))
	hashUint64(uint64(stats.TotalIters))
	for i := 0; i < n; i++ {
		q := int64(math.Round(gX[i] * 1.0e8))
		hashUint64(uint64(q))
	}
	return 0
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gHasher.Reset()

	// 1. Known-answer test: small 4x4 nonsymmetric system (N=16)
	buildAdvectionDiffusionCSR(&gMat, 4, 4, 1.0, 0.9, 1.4, -0.7, 0.2, gB[:], gXTrue[:])
	if err := runAndCheckCase(12, 60, 1e-11, false, 1); err != 0 {
		return err
	}

	// 2. Unpreconditioned Restarted GMRES(20) on 20x20 advection-diffusion (N=400)
	buildAdvectionDiffusionCSR(&gMat, 20, 20, 1.1, 0.85, 1.8, -1.2, 0.15, gB[:], gXTrue[:])
	if err := runAndCheckCase(20, 240, 1e-9, false, 2); err != 0 {
		return err
	}

	// 3. Right-ILU(0) Restarted GMRES(18) on anisotropic high-Peclet 24x24 (N=576)
	buildAdvectionDiffusionCSR(&gMat, 24, 24, 1.3, 0.45, 2.9, 1.5, 0.06, gB[:], gXTrue[:])
	if err := runAndCheckCase(18, 180, 1e-9, true, 3); err != 0 {
		return err
	}

	// 4. Right-ILU(0) Restarted GMRES(16) on asymmetric gyrator MNA network (N=360)
	buildGyratorNetworkCSR(&gMat, 180, gB[:], gXTrue[:])
	if err := runAndCheckCase(16, 160, 1e-9, true, 4); err != 0 {
		return err
	}

	return gHasher.Sum64()
}

func main() {}
