package main

import "math"

const DIISMax = 8

// Pulay DIIS (Direct Inversion in the Iterative Subspace) extrapolator.
// Stores a rolling history of Fock matrices and orthogonalized commutator error
// matrices e = X^T (F P S - S P F) X.
type DIISState struct {
	count int
	head  int
	focks [DIISMax][MaxBasis][MaxBasis]float64
	errs  [DIISMax][MaxBasis][MaxBasis]float64
	B     [DIISMax + 1][DIISMax + 1]float64
	M     [DIISMax + 1][DIISMax + 2]float64
	rhs   [DIISMax + 1]float64
	coef  [DIISMax + 1]float64
}

func (d *DIISState) reset() {
	d.count = 0
	d.head = 0
}

// Push current Fock matrix and compute commutator error e = X^T (FPS - SPF) X.
// Returns the RMS norm of the commutator error.
func (d *DIISState) push(
	n int,
	F, P, S, X *[MaxBasis][MaxBasis]float64,
	tmp1, tmp2, errAO *[MaxBasis][MaxBasis]float64,
) float64 {
	// tmp1 = F * P * S
	matMul(n, F, P, tmp2)
	matMul(n, tmp2, S, tmp1)

	// errAO = F*P*S - S*P*F  (note: (F*P*S)^T = S*P*F since F,P,S are symmetric!)
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			errAO[i][j] = tmp1[i][j] - tmp1[j][i]
		}
	}

	slot := d.head
	d.head = (d.head + 1) % DIISMax
	if d.count < DIISMax {
		d.count++
	}

	// Store F and orthogonalized error e = X^T * errAO * X
	simTransform(n, X, errAO, tmp1, &d.errs[slot])
	sumSq := 0.0
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			d.focks[slot][i][j] = F[i][j]
			ev := d.errs[slot][i][j]
			sumSq += ev * ev
		}
	}
	return math.Sqrt(sumSq) / float64(n)
}

// Extrapolate optimal linear combination F_diis = sum_k c_k F_k minimizing ||sum c_k e_k||^2
// subject to sum c_k = 1.
func (d *DIISState) extrapolate(n int, outF *[MaxBasis][MaxBasis]float64) bool {
	m := d.count
	if m < 2 {
		return false
	}

	for i := 0; i < m; i++ {
		for j := 0; j <= i; j++ {
			dot := 0.0
			for a := 0; a < n; a++ {
				for b := 0; b < n; b++ {
					dot += d.errs[i][a][b] * d.errs[j][a][b]
				}
			}
			d.B[i][j] = dot
			d.B[j][i] = dot
		}
		d.B[i][m] = -1.0
		d.B[m][i] = -1.0
		d.rhs[i] = 0.0
	}
	d.B[m][m] = 0.0
	d.rhs[m] = -1.0

	if !solveLinearSmall(m+1, &d.B, &d.M, &d.rhs, &d.coef) {
		return false
	}

	for a := 0; a < n; a++ {
		for b := 0; b < n; b++ {
			sum := 0.0
			for k := 0; k < m; k++ {
				sum += d.coef[k] * d.focks[k][a][b]
			}
			outF[a][b] = sum
		}
	}
	return true
}
