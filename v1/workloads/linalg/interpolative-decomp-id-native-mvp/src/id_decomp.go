package main

import "math"

type IDResult struct {
	M        int
	N        int
	Rank     int
	RelFrob  float64
	MaxCoeff float64
}

type IDWorkspace struct {
	QR    PivotedQRWorkspace
	B     [maxM * maxN]float64 // column-major m x k skeleton columns
	P     [maxN * maxN]float64 // column-major k x n interpolation matrix
	T     [maxN * maxN]float64 // column-major k x (n-k) back-substitution solution
	Ahat  [maxM * maxN]float64 // column-major m x n reconstructed matrix B * P
	Basis [maxN]int            // selected column indices J = Perm[0:k]
}

// ComputeInterpolativeDecomp factors A (m x n, column-major) as A ~ B * P,
// where B = A[:, J] consists of k actual columns of A and P has bounded entries
// with P[:, J] = I_k.
func ComputeInterpolativeDecomp(a []float64, m, n int, relTol float64, maxRank int, ws *IDWorkspace) IDResult {
	k := ColumnPivotedQR(a, m, n, relTol, maxRank, &ws.QR)

	res := IDResult{M: m, N: n, Rank: k}
	if k == 0 {
		return res
	}

	// 1. Copy skeleton basis columns B[:, j] = A[:, perm[j]]
	for j := 0; j < k; j++ {
		col := ws.QR.Perm[j]
		ws.Basis[j] = col
		srcBase := col * m
		dstBase := j * m
		copy(ws.B[dstBase:dstBase+m], a[srcBase:srcBase+m])
	}

	// 2. Solve R11 * T = R12 via upper-triangular back-substitution
	// R is column-major with leading dimension m.
	rem := n - k
	for c := 0; c < rem; c++ {
		rColBase := (k + c) * m
		tColBase := c * k
		for i := k - 1; i >= 0; i-- {
			sum := ws.QR.R[rColBase+i]
			for j := i + 1; j < k; j++ {
				sum -= ws.QR.R[j*m+i] * ws.T[tColBase+j]
			}
			diag := ws.QR.R[i*m+i]
			if math.Abs(diag) > 1e-14 {
				ws.T[tColBase+i] = sum / diag
			} else {
				ws.T[tColBase+i] = 0.0
			}
		}
	}

	// 3. Assemble P (k x n, column-major with leading dimension k)
	for idx := 0; idx < k*n; idx++ {
		ws.P[idx] = 0.0
	}
	for j := 0; j < k; j++ {
		origCol := ws.QR.Perm[j]
		ws.P[origCol*k+j] = 1.0
	}
	maxCoeff := 1.0
	for c := 0; c < rem; c++ {
		origCol := ws.QR.Perm[k+c]
		pBase := origCol * k
		tBase := c * k
		for i := 0; i < k; i++ {
			v := ws.T[tBase+i]
			ws.P[pBase+i] = v
			av := math.Abs(v)
			if av > maxCoeff {
				maxCoeff = av
			}
		}
	}
	res.MaxCoeff = maxCoeff

	// 4. Reconstruct Ahat = B * P and measure relative Frobenius error ||A - B*P||_F / ||A||_F
	aNorm2 := 0.0
	errNorm2 := 0.0
	for col := 0; col < n; col++ {
		aBase := col * m
		pBase := col * k
		for row := 0; row < m; row++ {
			sum := 0.0
			for j := 0; j < k; j++ {
				sum += ws.B[j*m+row] * ws.P[pBase+j]
			}
			ws.Ahat[aBase+row] = sum
			av := a[aBase+row]
			diff := av - sum
			aNorm2 += av * av
			errNorm2 += diff * diff
		}
	}
	if aNorm2 > 1e-30 {
		res.RelFrob = math.Sqrt(errNorm2 / aNorm2)
	}
	return res
}
