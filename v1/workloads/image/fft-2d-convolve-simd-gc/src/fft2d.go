package main

import (
	"math"
	"math/cmplx"
)

const (
	N     = 64
	LogN  = 6
	Total = N * N // 4096
)

var (
	gBitRev   [N]uint8
	gTwCos    [N / 2]float32
	gTwSin    [N / 2]float32
	gTablesOk bool
)

func initFftTables() {
	if gTablesOk {
		return
	}
	for i := 0; i < N; i++ {
		rev := uint8(0)
		x := i
		for b := 0; b < LogN; b++ {
			rev = (rev << 1) | uint8(x&1)
			x >>= 1
		}
		gBitRev[i] = rev
	}
	for k := 0; k < N/2; k++ {
		ang := -2.0 * math.Pi * float64(k) / float64(N)
		gTwCos[k] = float32(math.Cos(ang))
		gTwSin[k] = float32(math.Sin(ang))
	}
	gTablesOk = true
}

// fft1dRowsBatch4 executes 1D radix-2 Cooley-Tukey FFT across 4 adjacent rows simultaneously
// (split real/imag planes laid out for LLVM SIMD128 4-lane vectorization).
func fft1dRowsBatch4(re *[Total]float32, im *[Total]float32, baseRow int, inverse bool) {
	r0 := baseRow * N
	r1 := r0 + N
	r2 := r1 + N
	r3 := r2 + N

	// Bit-reversal permutation across 4 rows
	for i := 0; i < N; i++ {
		j := int(gBitRev[i])
		if i < j {
			re[r0+i], re[r0+j] = re[r0+j], re[r0+i]
			im[r0+i], im[r0+j] = im[r0+j], im[r0+i]
			re[r1+i], re[r1+j] = re[r1+j], re[r1+i]
			im[r1+i], im[r1+j] = im[r1+j], im[r1+i]
			re[r2+i], re[r2+j] = re[r2+j], re[r2+i]
			im[r2+i], im[r2+j] = im[r2+j], im[r2+i]
			re[r3+i], re[r3+j] = re[r3+j], re[r3+i]
			im[r3+i], im[r3+j] = im[r3+j], im[r3+i]
		}
	}

	sign := float32(1.0)
	if inverse {
		sign = -1.0
	}

	for stage := 1; stage <= LogN; stage++ {
		m := 1 << uint(stage)
		half := m >> 1
		step := N >> uint(stage)

		for k := 0; k < N; k += m {
			for j := 0; j < half; j++ {
				twIdx := j * step
				wr := gTwCos[twIdx]
				wi := sign * gTwSin[twIdx]

				p := k + j
				q := p + half

				// Process 4 rows in lockstep
				ar0, ai0 := re[r0+p], im[r0+p]
				br0, bi0 := re[r0+q], im[r0+q]
				tr0 := wr*br0 - wi*bi0
				ti0 := wr*bi0 + wi*br0
				re[r0+p], im[r0+p] = ar0+tr0, ai0+ti0
				re[r0+q], im[r0+q] = ar0-tr0, ai0-ti0

				ar1, ai1 := re[r1+p], im[r1+p]
				br1, bi1 := re[r1+q], im[r1+q]
				tr1 := wr*br1 - wi*bi1
				ti1 := wr*bi1 + wi*br1
				re[r1+p], im[r1+p] = ar1+tr1, ai1+ti1
				re[r1+q], im[r1+q] = ar1-tr1, ai1-ti1

				ar2, ai2 := re[r2+p], im[r2+p]
				br2, bi2 := re[r2+q], im[r2+q]
				tr2 := wr*br2 - wi*bi2
				ti2 := wr*bi2 + wi*br2
				re[r2+p], im[r2+p] = ar2+tr2, ai2+ti2
				re[r2+q], im[r2+q] = ar2-tr2, ai2-ti2

				ar3, ai3 := re[r3+p], im[r3+p]
				br3, bi3 := re[r3+q], im[r3+q]
				tr3 := wr*br3 - wi*bi3
				ti3 := wr*bi3 + wi*br3
				re[r3+p], im[r3+p] = ar3+tr3, ai3+ti3
				re[r3+q], im[r3+q] = ar3-tr3, ai3-ti3
			}
		}
	}
}

func transposePlane(re *[Total]float32, im *[Total]float32) {
	for y := 0; y < N; y++ {
		for x := y + 1; x < N; x++ {
			a := y*N + x
			b := x*N + y
			re[a], re[b] = re[b], re[a]
			im[a], im[b] = im[b], im[a]
		}
	}
}

// FFT2D performs in-place 64x64 2D Radix-2 FFT (or inverse FFT with 1/N^2 scaling).
func FFT2D(re *[Total]float32, im *[Total]float32, inverse bool) {
	initFftTables()

	for y := 0; y < N; y += 4 {
		fft1dRowsBatch4(re, im, y, inverse)
	}
	transposePlane(re, im)
	for y := 0; y < N; y += 4 {
		fft1dRowsBatch4(re, im, y, inverse)
	}
	transposePlane(re, im)

	if inverse {
		const invN2 = float32(1.0 / float64(Total))
		for i := 0; i < Total; i += 4 {
			re[i+0] *= invN2
			re[i+1] *= invN2
			re[i+2] *= invN2
			re[i+3] *= invN2
			im[i+0] *= invN2
			im[i+1] *= invN2
			im[i+2] *= invN2
			im[i+3] *= invN2
		}
	}
}

// Verify1DRowWithCmplx checks a 1D slice against Go stdlib math/cmplx DFT.
func Verify1DRowWithCmplx(src *[N]float32, fftRe *[N]float32, fftIm *[N]float32) float64 {
	var maxDiff float64
	for k := 0; k < N; k += 8 {
		var sum complex128
		for n := 0; n < N; n++ {
			ang := -2.0 * math.Pi * float64(k*n) / float64(N)
			sum += complex(float64(src[n]), 0) * cmplx.Exp(complex(0, ang))
		}
		d := cmplx.Abs(sum - complex(float64(fftRe[k]), float64(fftIm[k])))
		if d > maxDiff {
			maxDiff = d
		}
	}
	return maxDiff
}
