package main

import "math"

// Static workspace so TinyGo leaking GC performs zero allocations inside benchmark().
var (
	gTA   [MaxN * MaxN]float64
	gUA   [MaxN * MaxN]float64
	gTB   [MaxN * MaxN]float64
	gVB   [MaxN * MaxN]float64
	gCT   [MaxN * MaxN]float64
	gTmp  [MaxN * MaxN]float64
	gWork [MaxN]float64
)

// solveSmallDense solves M * x = b for dim <= 4 using Gaussian elimination with partial pivoting.
func solveSmallDense(m *[4][4]float64, b *[4]float64, x *[4]float64, dim int) bool {
	for k := 0; k < dim; k++ {
		piv := k
		best := math.Abs(m[k][k])
		for i := k + 1; i < dim; i++ {
			v := math.Abs(m[i][k])
			if v > best {
				best = v
				piv = i
			}
		}
		if best < 1e-14 {
			return false
		}
		if piv != k {
			for j := k; j < dim; j++ {
				m[k][j], m[piv][j] = m[piv][j], m[k][j]
			}
			b[k], b[piv] = b[piv], b[k]
		}
		inv := 1.0 / m[k][k]
		for i := k + 1; i < dim; i++ {
			f := m[i][k] * inv
			for j := k + 1; j < dim; j++ {
				m[i][j] -= f * m[k][j]
			}
			b[i] -= f * b[k]
		}
	}
	for i := dim - 1; i >= 0; i-- {
		sum := b[i]
		for j := i + 1; j < dim; j++ {
			sum -= m[i][j] * x[j]
		}
		x[i] = sum / m[i][i]
	}
	return true
}

// solveSylvesterBlock solves T_A[k0..k0+da, k0..k0+da] * Y + Y * T_B[l0..l0+db, l0..l0+db] = rhs
// uniformly for da, db in {1, 2}.
func solveSylvesterBlock(k0, da, l0, db int) bool {
	dim := da * db
	var mat [4][4]float64
	var rhs [4]float64
	var sol [4]float64

	for r := 0; r < da; r++ {
		for c := 0; c < db; c++ {
			row := r*db + c
			rhs[row] = gCT[(k0+r)*MaxN+(l0+c)]
			for s := 0; s < da; s++ {
				mat[row][s*db+c] += gTA[(k0+r)*MaxN+(k0+s)]
			}
			for t := 0; t < db; t++ {
				mat[row][r*db+t] += gTB[(l0+t)*MaxN+(l0+c)]
			}
		}
	}

	if !solveSmallDense(&mat, &rhs, &sol, dim) {
		return false
	}

	for r := 0; r < da; r++ {
		for c := 0; c < db; c++ {
			gCT[(k0+r)*MaxN+(l0+c)] = sol[r*db+c]
		}
	}
	return true
}

// solveSylvester solves A * X + X * B = C using the Bartels-Stewart algorithm.
// A is m x m, B is n x n, C and X are m x n (row-major).
func solveSylvester(a, b, c, x []float64, m, n int) bool {
	if !realSchur(a, m, &gTA, &gUA, &gWork) {
		return false
	}
	if !realSchur(b, n, &gTB, &gVB, &gWork) {
		return false
	}

	// gTmp = U^T * C
	for i := 0; i < m; i++ {
		for j := 0; j < n; j++ {
			sum := 0.0
			for k := 0; k < m; k++ {
				sum += gUA[k*MaxN+i] * c[k*n+j]
			}
			gTmp[i*MaxN+j] = sum
		}
	}

	// gCT = gTmp * V = U^T * C * V
	for i := 0; i < m; i++ {
		for j := 0; j < n; j++ {
			sum := 0.0
			for k := 0; k < n; k++ {
				sum += gTmp[i*MaxN+k] * gVB[k*MaxN+j]
			}
			gCT[i*MaxN+j] = sum
		}
	}

	// Sweep columns l forward (0..n-1) and rows k backward (m-1..0)
	l0 := 0
	for l0 < n {
		db := 1
		if l0+1 < n && gTB[(l0+1)*MaxN+l0] != 0.0 {
			db = 2
		}

		k1 := m - 1
		for k1 >= 0 {
			da := 1
			k0 := k1
			if k1-1 >= 0 && gTA[k1*MaxN+(k1-1)] != 0.0 {
				da = 2
				k0 = k1 - 1
			}

			// Subtract sum_{p > k1} T_A[k0..k1, p] * Y[p, l0..l0+db-1]
			for r := 0; r < da; r++ {
				for c := 0; c < db; c++ {
					sub := 0.0
					for p := k1 + 1; p < m; p++ {
						sub += gTA[(k0+r)*MaxN+p] * gCT[p*MaxN+(l0+c)]
					}
					for q := 0; q < l0; q++ {
						sub += gCT[(k0+r)*MaxN+q] * gTB[q*MaxN+(l0+c)]
					}
					gCT[(k0+r)*MaxN+(l0+c)] -= sub
				}
			}

			if !solveSylvesterBlock(k0, da, l0, db) {
				return false
			}

			k1 = k0 - 1
		}

		l0 += db
	}

	// Back-transform X = U * Y * V^T
	// gTmp = U * gCT
	for i := 0; i < m; i++ {
		for j := 0; j < n; j++ {
			sum := 0.0
			for k := 0; k < m; k++ {
				sum += gUA[i*MaxN+k] * gCT[k*MaxN+j]
			}
			gTmp[i*MaxN+j] = sum
		}
	}
	// X = gTmp * V^T
	for i := 0; i < m; i++ {
		for j := 0; j < n; j++ {
			sum := 0.0
			for k := 0; k < n; k++ {
				sum += gTmp[i*MaxN+k] * gVB[j*MaxN+k]
			}
			x[i*n+j] = sum
		}
	}
	return true
}

// sylvesterResidual computes ||A*X + X*B - C||_F / ||C||_F.
func sylvesterResidual(a, b, c, x []float64, m, n int) float64 {
	errSq := 0.0
	cSq := 0.0
	for i := 0; i < m; i++ {
		for j := 0; j < n; j++ {
			ax := 0.0
			for k := 0; k < m; k++ {
				ax += a[i*m+k] * x[k*n+j]
			}
			xb := 0.0
			for k := 0; k < n; k++ {
				xb += x[i*n+k] * b[k*n+j]
			}
			r := (ax + xb) - c[i*n+j]
			errSq += r * r
			cSq += c[i*n+j] * c[i*n+j]
		}
	}
	if cSq == 0.0 {
		return math.Sqrt(errSq)
	}
	return math.Sqrt(errSq / cSq)
}
