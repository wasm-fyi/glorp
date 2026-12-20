package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
)

var (
	gA      [maxM * maxN]float64
	gWs     IDWorkspace
	gHasher = fnv.New64a()
	gBuf8   [8]byte
)

func hashUint64(v uint64) {
	binary.LittleEndian.PutUint64(gBuf8[:], v)
	_, _ = gHasher.Write(gBuf8[:])
}

func buildExactLowRank(m, n, trueRank int) {
	for idx := 0; idx < m*n; idx++ {
		gA[idx] = 0.0
	}
	for r := 0; r < trueRank; r++ {
		scale := 1.0 / float64(r+1)
		for col := 0; col < n; col++ {
			vCol := math.Cos(float64((r+1)*(col+1))*0.37) + 0.15*float64(col%5)
			base := col * m
			for row := 0; row < m; row++ {
				uRow := math.Sin(float64((r+1)*(row+1))*0.29) + 0.2*float64((row+r)%3)
				gA[base+row] += scale * uRow * vCol
			}
		}
	}
}

func buildCauchyKernel(m, n int) {
	for col := 0; col < n; col++ {
		y := 1.0 + 3.5*float64(col)/float64(n)
		base := col * m
		for row := 0; row < m; row++ {
			x := 0.5 + 3.0*float64(row)/float64(m)
			gA[base+row] = 1.0 / (x + y)
		}
	}
}

func buildGaussianRBF(m, n int, lengthScale float64) {
	inv2L2 := 1.0 / (2.0 * lengthScale * lengthScale)
	for col := 0; col < n; col++ {
		y := -1.5 + 3.0*float64(col)/float64(n-1)
		base := col * m
		for row := 0; row < m; row++ {
			x := -1.5 + 3.0*float64(row)/float64(m-1)
			d := x - y
			gA[base+row] = math.Exp(-d * d * inv2L2)
		}
	}
}

func runIDCase(m, n int, relTol float64, maxRank int, maxAllowedErr, maxAllowedCoeff float64, tag uint64) uint64 {
	res := ComputeInterpolativeDecomp(gA[:m*n], m, n, relTol, maxRank, &gWs)
	if res.Rank <= 0 || res.RelFrob > maxAllowedErr || res.MaxCoeff > maxAllowedCoeff {
		return 0xDEAD0000 | tag
	}

	// Verify skeleton identity columns in P: P[:, J[j]] == e_j
	k := res.Rank
	for j := 0; j < k; j++ {
		col := gWs.Basis[j]
		pBase := col * k
		for i := 0; i < k; i++ {
			target := 0.0
			if i == j {
				target = 1.0
			}
			if math.Abs(gWs.P[pBase+i]-target) > 1e-12 {
				return 0xDEAD1000 | tag
			}
		}
	}

	hashUint64(uint64(res.M))
	hashUint64(uint64(res.N))
	hashUint64(uint64(res.Rank))
	for j := 0; j < k; j++ {
		hashUint64(uint64(gWs.Basis[j]))
	}
	for idx := 0; idx < k*n; idx++ {
		q := int64(math.Round(gWs.P[idx] * 1.0e8))
		hashUint64(uint64(q))
	}
	hashUint64(uint64(math.Round(res.RelFrob * 1.0e12)))
	return 0
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gHasher.Reset()

	// 1. Known-answer test: exact rank-4 matrix (16 x 24)
	buildExactLowRank(16, 24, 4)
	if err := runIDCase(16, 24, 1e-12, 16, 1e-11, 20.0, 1); err != 0 {
		return err
	}

	// 2. Cauchy kernel (48 x 64): smooth singular value decay -> compact ID skeleton
	buildCauchyKernel(48, 64)
	if err := runIDCase(48, 64, 1e-7, 32, 1e-5, 25.0, 2); err != 0 {
		return err
	}

	// 3. Gaussian RBF kernel (44 x 60, ell = 0.65)
	buildGaussianRBF(44, 60, 0.65)
	if err := runIDCase(44, 60, 1e-6, 32, 1e-4, 25.0, 3); err != 0 {
		return err
	}

	// 4. Rank-12 structured low-rank matrix (56 x 56)
	buildExactLowRank(56, 56, 12)
	if err := runIDCase(56, 56, 1e-10, 16, 1e-9, 25.0, 4); err != 0 {
		return err
	}

	return gHasher.Sum64()
}

func main() {}
