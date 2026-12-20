package main

import "math"

type GivensHessenberg struct {
	Cs [maxM]float64
	Sn [maxM]float64
	G  [maxM + 1]float64
	Y  [maxM]float64
}

func (gh *GivensHessenberg) Reset(beta float64, m int) {
	for i := 0; i <= m; i++ {
		gh.G[i] = 0.0
	}
	gh.G[0] = beta
	for i := 0; i < m; i++ {
		gh.Cs[i] = 0.0
		gh.Sn[i] = 0.0
		gh.Y[i] = 0.0
	}
}

// ApplyColumnRotations applies prior Givens rotations to column j of H,
// computes the new plane rotation (c_j, s_j) eliminating H[j+1][j], and updates G.
func (gh *GivensHessenberg) ApplyColumnRotations(h *[maxM + 1][maxM]float64, j int) float64 {
	for i := 0; i < j; i++ {
		t := gh.Cs[i]*h[i][j] + gh.Sn[i]*h[i+1][j]
		h[i+1][j] = -gh.Sn[i]*h[i][j] + gh.Cs[i]*h[i+1][j]
		h[i][j] = t
	}

	a := h[j][j]
	b := h[j+1][j]
	r := math.Hypot(a, b)
	if r < 1e-30 {
		gh.Cs[j] = 1.0
		gh.Sn[j] = 0.0
	} else {
		gh.Cs[j] = a / r
		gh.Sn[j] = b / r
	}

	h[j][j] = gh.Cs[j]*a + gh.Sn[j]*b
	h[j+1][j] = 0.0

	gj := gh.G[j]
	gh.G[j] = gh.Cs[j] * gj
	gh.G[j+1] = -gh.Sn[j] * gj
	return math.Abs(gh.G[j+1])
}

// BackSubstituteR solves the upper-triangular system R[0:k][0:k] * y = G[0:k].
func (gh *GivensHessenberg) BackSubstituteR(r *[maxM + 1][maxM]float64, k int) {
	for i := k - 1; i >= 0; i-- {
		sum := gh.G[i]
		for col := i + 1; col < k; col++ {
			sum -= r[i][col] * gh.Y[col]
		}
		diag := r[i][i]
		if math.Abs(diag) > 1e-30 {
			gh.Y[i] = sum / diag
		} else {
			gh.Y[i] = 0.0
		}
	}
}
