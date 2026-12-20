package main

import "math"

func matMul(n int, A, B, C *[MaxBasis][MaxBasis]float64) {
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			sum := 0.0
			for k := 0; k < n; k++ {
				sum += A[i][k] * B[k][j]
			}
			C[i][j] = sum
		}
	}
}

func matMulATB(n int, A, B, C *[MaxBasis][MaxBasis]float64) {
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			sum := 0.0
			for k := 0; k < n; k++ {
				sum += A[k][i] * B[k][j]
			}
			C[i][j] = sum
		}
	}
}

// Compute C = X^T * A * X using tmp buffer
func simTransform(n int, X, A, tmp, C *[MaxBasis][MaxBasis]float64) {
	matMul(n, A, X, tmp)
	matMulATB(n, X, tmp, C)
}

// Symmetric Jacobi eigensolver: diagonalizes symmetric n x n matrix A (using scratch D).
// Outputs eigenvalues sorted ascending in evals and corresponding orthonormal eigenvectors as columns of V.
func jacobiEigen(n int, A, D *[MaxBasis][MaxBasis]float64, evals *[MaxBasis]float64, V *[MaxBasis][MaxBasis]float64) {
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			D[i][j] = A[i][j]
			if i == j {
				V[i][j] = 1.0
			} else {
				V[i][j] = 0.0
			}
		}
	}

	const maxSweeps = 100
	for sweep := 0; sweep < maxSweeps; sweep++ {
		maxOff := 0.0
		p, q := 0, 1
		for i := 0; i < n; i++ {
			for j := i + 1; j < n; j++ {
				v := math.Abs(D[i][j])
				if v > maxOff {
					maxOff = v
					p, q = i, j
				}
			}
		}
		if maxOff < 1.0e-13 {
			break
		}

		app := D[p][p]
		aqq := D[q][q]
		apq := D[p][q]

		tau := (aqq - app) / (2.0 * apq)
		var t float64
		if tau >= 0.0 {
			t = 1.0 / (tau + math.Sqrt(1.0+tau*tau))
		} else {
			t = -1.0 / (-tau + math.Sqrt(1.0+tau*tau))
		}
		c := 1.0 / math.Sqrt(1.0+t*t)
		s := t * c

		D[p][p] = app - t*apq
		D[q][q] = aqq + t*apq
		D[p][q] = 0.0
		D[q][p] = 0.0

		for k := 0; k < n; k++ {
			if k == p || k == q {
				continue
			}
			dkp := D[k][p]
			dkq := D[k][q]
			D[k][p] = c*dkp - s*dkq
			D[p][k] = D[k][p]
			D[k][q] = s*dkp + c*dkq
			D[q][k] = D[k][q]
		}
		for k := 0; k < n; k++ {
			vkp := V[k][p]
			vkq := V[k][q]
			V[k][p] = c*vkp - s*vkq
			V[k][q] = s*vkp + c*vkq
		}
	}

	for i := 0; i < n; i++ {
		evals[i] = D[i][i]
	}

	// Selection sort eigenvalues ascending and permute eigenvector columns
	for i := 0; i < n-1; i++ {
		minIdx := i
		for j := i + 1; j < n; j++ {
			if evals[j] < evals[minIdx] {
				minIdx = j
			}
		}
		if minIdx != i {
			evals[i], evals[minIdx] = evals[minIdx], evals[i]
			for k := 0; k < n; k++ {
				V[k][i], V[k][minIdx] = V[k][minIdx], V[k][i]
			}
		}
	}

	// Canonicalize eigenvector sign so largest-magnitude entry is positive (guarantees determinism)
	for j := 0; j < n; j++ {
		maxAbs := 0.0
		sign := 1.0
		for i := 0; i < n; i++ {
			a := math.Abs(V[i][j])
			if a > maxAbs+1.0e-12 {
				maxAbs = a
				if V[i][j] < 0.0 {
					sign = -1.0
				} else {
					sign = 1.0
				}
			}
		}
		if sign < 0.0 {
			for i := 0; i < n; i++ {
				V[i][j] = -V[i][j]
			}
		}
	}
}

// Compute symmetric Lowdin orthogonalizer X = S^(-1/2) = U * s^(-1/2) * U^T
func buildSymmetricOrthogonalizer(
	n int,
	S, X, U, D *[MaxBasis][MaxBasis]float64,
	evals *[MaxBasis]float64,
) {
	jacobiEigen(n, S, D, evals, U)

	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			sum := 0.0
			for k := 0; k < n; k++ {
				if evals[k] > 1.0e-12 {
					sum += U[i][k] * (1.0 / math.Sqrt(evals[k])) * U[j][k]
				}
			}
			X[i][j] = sum
		}
	}
}

// Dense linear solver A * x = b with partial pivoting (n <= DIISMax+1)
func solveLinearSmall(
	n int,
	A *[DIISMax + 1][DIISMax + 1]float64,
	M *[DIISMax + 1][DIISMax + 2]float64,
	b *[DIISMax + 1]float64,
	x *[DIISMax + 1]float64,
) bool {
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			M[i][j] = A[i][j]
		}
		M[i][n] = b[i]
	}

	for col := 0; col < n; col++ {
		pivot := col
		maxVal := math.Abs(M[col][col])
		for row := col + 1; row < n; row++ {
			v := math.Abs(M[row][col])
			if v > maxVal {
				maxVal = v
				pivot = row
			}
		}
		if maxVal < 1.0e-15 {
			return false
		}
		if pivot != col {
			for j := col; j <= n; j++ {
				M[col][j], M[pivot][j] = M[pivot][j], M[col][j]
			}
		}
		invPiv := 1.0 / M[col][col]
		for row := col + 1; row < n; row++ {
			fac := M[row][col] * invPiv
			for j := col + 1; j <= n; j++ {
				M[row][j] -= fac * M[col][j]
			}
		}
	}

	for i := n - 1; i >= 0; i-- {
		sum := M[i][n]
		for j := i + 1; j < n; j++ {
			sum -= M[i][j] * x[j]
		}
		x[i] = sum / M[i][i]
	}
	return true
}
