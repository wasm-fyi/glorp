package main

import (
	"encoding/binary"
	"hash/crc32"
	"math"
)

var (
	gCSR     CSRMatrix
	gCSRBack CSRMatrix
	gCSC     CSCMatrix
	gNext    [numRows]int32
	gVecX    [numCols]float64
	gVecZ    [numCols]float64
	gVecY    [numRows]float64
	gVecW    [numRows]float64
	gOutBuf  [(numRows + numCols) * 4]byte
)

func dot(a, b []float64) float64 {
	s := 0.0
	for i := 0; i < len(a); i++ {
		s += a[i] * b[i]
	}
	return s
}

func normalize(v []float64) float64 {
	n := math.Sqrt(dot(v, v))
	if n > 1e-15 {
		inv := 1.0 / n
		for i := 0; i < len(v); i++ {
			v[i] *= inv
		}
	}
	return n
}

//go:wasmexport benchmark
func benchmark() uint32 {
	buildProceduralCSR(&gCSR)
	csrToCSC(&gCSR, &gCSC, gNext[:])
	cscToCSR(&gCSC, &gCSRBack, gNext[:])

	// 1. Verify exact round-trip CSR -> CSC -> CSR
	if gCSRBack.NNZ != gCSR.NNZ {
		return 0xDEAD0001
	}
	for r := 0; r <= numRows; r++ {
		if gCSRBack.RowPtr[r] != gCSR.RowPtr[r] {
			return 0xDEAD0002
		}
	}
	for k := 0; k < gCSR.NNZ; k++ {
		if gCSRBack.ColIdx[k] != gCSR.ColIdx[k] || gCSRBack.Vals[k] != gCSR.Vals[k] {
			return 0xDEAD0003
		}
	}

	// 2. Initialize vectors x (len numCols) and w (len numRows)
	for c := 0; c < numCols; c++ {
		gVecX[c] = math.Sin(0.11*float64(c+1)) + 0.35*math.Cos(0.23*float64(c))
	}
	for r := 0; r < numRows; r++ {
		gVecW[r] = math.Cos(0.09*float64(r+1)) - 0.25*math.Sin(0.17*float64(r))
		gVecY[r] = 0.0
	}

	// 3. Verify adjoint identity: <A*x, w> == <x, A^T*w>
	cscSpMV(&gCSC, 1.0, gVecX[:], 0.0, gVecY[:])
	cscSpMVTranspose(&gCSC, gVecW[:], gVecZ[:])
	lhs := dot(gVecY[:], gVecW[:])
	rhs := dot(gVecX[:], gVecZ[:])
	if math.Abs(lhs-rhs) > 1e-10*(1.0+math.Abs(lhs)) {
		return 0xDEAD0004
	}

	// 4. Multi-step normalized Golub-Kahan / Lanczos bidiagonalization sweeps
	sigmaSum := 0.0
	for step := 0; step < 24; step++ {
		cscSpMV(&gCSC, 1.0, gVecX[:], -0.15, gVecY[:])
		s1 := normalize(gVecY[:])
		cscSpMVTranspose(&gCSC, gVecY[:], gVecZ[:])
		s2 := normalize(gVecZ[:])
		copy(gVecX[:], gVecZ[:])
		sigmaSum += s1 + s2
	}

	// 5. Quantize y and x into little-endian bytes and hash with IEEE CRC-32
	pos := 0
	for i := 0; i < numRows; i++ {
		v := gVecY[i] * 1e6
		if v > 2e9 {
			v = 2e9
		} else if v < -2e9 {
			v = -2e9
		}
		binary.LittleEndian.PutUint32(gOutBuf[pos:pos+4], uint32(int32(v)))
		pos += 4
	}
	for i := 0; i < numCols; i++ {
		v := gVecZ[i] * 1e6
		if v > 2e9 {
			v = 2e9
		} else if v < -2e9 {
			v = -2e9
		}
		binary.LittleEndian.PutUint32(gOutBuf[pos:pos+4], uint32(int32(v)))
		pos += 4
	}

	return crc32.ChecksumIEEE(gOutBuf[:pos]) ^ uint32(int32(sigmaSum*1000.0)) ^ uint32(gCSR.NNZ)
}

func main() {}
