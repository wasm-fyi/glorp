package main

import "math"

const MaxN = 48

// Preallocated workspace so repeated benchmark() invocations never grow the leaking heap.
type Workspace struct {
	A   [MaxN * MaxN]float64
	E   [MaxN * MaxN]float64
	AT  [MaxN * MaxN]float64
	As  [MaxN * MaxN]float64
	Es  [MaxN * MaxN]float64
	A2  [MaxN * MaxN]float64
	A4  [MaxN * MaxN]float64
	A6  [MaxN * MaxN]float64
	M2  [MaxN * MaxN]float64
	M4  [MaxN * MaxN]float64
	M6  [MaxN * MaxN]float64
	U   [MaxN * MaxN]float64
	V   [MaxN * MaxN]float64
	LU  [MaxN * MaxN]float64
	LV  [MaxN * MaxN]float64
	W1  [MaxN * MaxN]float64
	W2  [MaxN * MaxN]float64
	LW1 [MaxN * MaxN]float64
	LW2 [MaxN * MaxN]float64
	T1  [MaxN * MaxN]float64
	T2  [MaxN * MaxN]float64
	D1  [MaxN * MaxN]float64
	D2  [MaxN * MaxN]float64
	R   [MaxN * MaxN]float64
	L   [MaxN * MaxN]float64
	X2  [MaxN * MaxN]float64
	L2  [MaxN * MaxN]float64
	// Scratch for 2n x 2n block-triangular cross-check (n <= 16 -> 2n <= 32)
	B2A [MaxN * MaxN]float64
	B2U [MaxN * MaxN]float64
	B2V [MaxN * MaxN]float64
	B2R [MaxN * MaxN]float64
	B22 [MaxN * MaxN]float64
	B24 [MaxN * MaxN]float64
	B26 [MaxN * MaxN]float64
	B2W [MaxN * MaxN]float64
}

func matZero(dst []float64, n int) {
	lim := n * n
	for i := 0; i < lim; i++ {
		dst[i] = 0
	}
}

func matCopy(dst, src []float64, n int) {
	lim := n * n
	for i := 0; i < lim; i++ {
		dst[i] = src[i]
	}
}

func matIdentity(dst []float64, n int) {
	matZero(dst, n)
	for i := 0; i < n; i++ {
		dst[i*n+i] = 1.0
	}
}

func matScale(dst, src []float64, n int, s float64) {
	lim := n * n
	for i := 0; i < lim; i++ {
		dst[i] = src[i] * s
	}
}

func matAdd(dst, a, b []float64, n int) {
	lim := n * n
	for i := 0; i < lim; i++ {
		dst[i] = a[i] + b[i]
	}
}

func matSub(dst, a, b []float64, n int) {
	lim := n * n
	for i := 0; i < lim; i++ {
		dst[i] = a[i] - b[i]
	}
}

func matMul(dst, a, b []float64, n int) {
	for i := 0; i < n; i++ {
		row := i * n
		for j := 0; j < n; j++ {
			dst[row+j] = 0
		}
		for k := 0; k < n; k++ {
			aik := a[row+k]
			if aik == 0 {
				continue
			}
			krow := k * n
			for j := 0; j < n; j++ {
				dst[row+j] += aik * b[krow+j]
			}
		}
	}
}

func matNorm1(a []float64, n int) float64 {
	maxCol := 0.0
	for j := 0; j < n; j++ {
		colSum := 0.0
		for i := 0; i < n; i++ {
			colSum += math.Abs(a[i*n+j])
		}
		if colSum > maxCol {
			maxCol = colSum
		}
	}
	return maxCol
}

func matNormF(a []float64, n int) float64 {
	sum := 0.0
	lim := n * n
	for i := 0; i < lim; i++ {
		sum += a[i] * a[i]
	}
	return math.Sqrt(sum)
}

// solveTwoRHS factorizes D (n x n) in-place with partial pivoting and solves
// D * X1 = B1 and D * X2 = B2 simultaneously (if B2 is non-nil).
func solveTwoRHS(D, B1, B2 []float64, n int) bool {
	for k := 0; k < n; k++ {
		piv := k
		maxVal := math.Abs(D[k*n+k])
		for i := k + 1; i < n; i++ {
			v := math.Abs(D[i*n+k])
			if v > maxVal {
				maxVal = v
				piv = i
			}
		}
		if maxVal < 1e-30 {
			return false
		}
		if piv != k {
			for j := k; j < n; j++ {
				D[k*n+j], D[piv*n+j] = D[piv*n+j], D[k*n+j]
			}
			for j := 0; j < n; j++ {
				B1[k*n+j], B1[piv*n+j] = B1[piv*n+j], B1[k*n+j]
				if B2 != nil {
					B2[k*n+j], B2[piv*n+j] = B2[piv*n+j], B2[k*n+j]
				}
			}
		}

		diag := D[k*n+k]
		for i := k + 1; i < n; i++ {
			f := D[i*n+k] / diag
			D[i*n+k] = 0
			for j := k + 1; j < n; j++ {
				D[i*n+j] -= f * D[k*n+j]
			}
			for j := 0; j < n; j++ {
				B1[i*n+j] -= f * B1[k*n+j]
				if B2 != nil {
					B2[i*n+j] -= f * B2[k*n+j]
				}
			}
		}
	}

	// Back-substitution for B1 (and B2 if provided)
	for k := n - 1; k >= 0; k-- {
		diag := D[k*n+k]
		for j := 0; j < n; j++ {
			s1 := B1[k*n+j]
			for c := k + 1; c < n; c++ {
				s1 -= D[k*n+c] * B1[c*n+j]
			}
			B1[k*n+j] = s1 / diag

			if B2 != nil {
				s2 := B2[k*n+j]
				for c := k + 1; c < n; c++ {
					s2 -= D[k*n+c] * B2[c*n+j]
				}
				B2[k*n+j] = s2 / diag
			}
		}
	}
	return true
}
