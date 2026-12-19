package main

import "math"

const maxOrder = 12

// PadeApproximant stores rational function P(z)/Q(z) of degree [L/M].
type PadeApproximant struct {
	L int
	M int
	P [maxOrder + 1]float64
	Q [maxOrder + 1]float64
}

// BuildPade constructs an [L/M] Pade approximant from Maclaurin coefficients c[0..L+M]
// by solving the M x M Toeplitz/Hankel denominator system with partial pivoting.
func BuildPade(c []float64, L, M int) (PadeApproximant, bool) {
	var pad PadeApproximant
	if L < 0 || M < 0 || L > maxOrder || M > maxOrder || len(c) < L+M+1 {
		return pad, false
	}
	pad.L = L
	pad.M = M
	pad.Q[0] = 1.0

	if M > 0 {
		var mat [maxOrder][maxOrder + 1]float64
		for i := 0; i < M; i++ {
			rowIdx := L + 1 + i
			for j := 0; j < M; j++ {
				col := rowIdx - (j + 1)
				if col >= 0 && col < len(c) {
					mat[i][j] = c[col]
				}
			}
			mat[i][M] = -c[rowIdx]
		}

		// Gaussian elimination with partial pivoting
		for k := 0; k < M; k++ {
			pivot := k
			best := math.Abs(mat[k][k])
			for r := k + 1; r < M; r++ {
				v := math.Abs(mat[r][k])
				if v > best {
					best = v
					pivot = r
				}
			}
			if best < 1e-15 {
				return pad, false
			}
			if pivot != k {
				for j := k; j <= M; j++ {
					mat[k][j], mat[pivot][j] = mat[pivot][j], mat[k][j]
				}
			}
			inv := 1.0 / mat[k][k]
			for r := k + 1; r < M; r++ {
				factor := mat[r][k] * inv
				if factor == 0.0 {
					continue
				}
				for j := k; j <= M; j++ {
					mat[r][j] -= factor * mat[k][j]
				}
			}
		}

		for i := M - 1; i >= 0; i-- {
			sum := mat[i][M]
			for j := i + 1; j < M; j++ {
				sum -= mat[i][j] * pad.Q[j+1]
			}
			pad.Q[i+1] = sum / mat[i][i]
		}
	}

	// Numerator coefficients via Cauchy product P = C * Q mod z^(L+1)
	for k := 0; k <= L; k++ {
		sum := 0.0
		lim := k
		if lim > M {
			lim = M
		}
		for j := 0; j <= lim; j++ {
			sum += c[k-j] * pad.Q[j]
		}
		pad.P[k] = sum
	}
	return pad, true
}

func (p *PadeApproximant) EvalReal(x float64) float64 {
	num := p.P[p.L]
	for i := p.L - 1; i >= 0; i-- {
		num = num*x + p.P[i]
	}
	den := p.Q[p.M]
	for i := p.M - 1; i >= 0; i-- {
		den = den*x + p.Q[i]
	}
	return num / den
}

func (p *PadeApproximant) EvalComplex(z complex128) complex128 {
	num := complex(p.P[p.L], 0)
	for i := p.L - 1; i >= 0; i-- {
		num = num*z + complex(p.P[i], 0)
	}
	den := complex(p.Q[p.M], 0)
	for i := p.M - 1; i >= 0; i-- {
		den = den*z + complex(p.Q[i], 0)
	}
	return num / den
}
