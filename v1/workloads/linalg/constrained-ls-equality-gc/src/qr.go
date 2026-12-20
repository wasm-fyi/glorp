package main

import "math"

// householderQRFactor computes R in-place in mat (rows x cols, row-major with stride cols)
// and optionally accumulates full orthogonal matrix Q (rows x rows, row-major with stride rows).
// If qOut is nil, it instead applies Q^T directly to rhs (length rows).
func householderQR(mat []float64, rows, cols int, qOut []float64, rhs []float64, vBuf []float64) bool {
	if qOut != nil {
		for r := 0; r < rows; r++ {
			for c := 0; c < rows; c++ {
				if r == c {
					qOut[r*rows+c] = 1.0
				} else {
					qOut[r*rows+c] = 0.0
				}
			}
		}
	}

	limit := cols
	if rows < limit {
		limit = rows
	}

	for k := 0; k < limit; k++ {
		normSq := 0.0
		for i := k; i < rows; i++ {
			val := mat[i*cols+k]
			vBuf[i] = val
			normSq += val * val
		}
		normX := math.Sqrt(normSq)
		if normX < 1e-14 {
			return false
		}

		x0 := vBuf[k]
		var alpha float64
		if x0 >= 0.0 {
			alpha = -normX
		} else {
			alpha = normX
		}
		vBuf[k] = x0 - alpha

		vNormSq := 0.0
		for i := k; i < rows; i++ {
			vNormSq += vBuf[i] * vBuf[i]
		}
		if vNormSq < 1e-28 {
			continue
		}
		tau := 2.0 / vNormSq

		// Apply H = I - tau * v * v^T from the left to mat[k:rows, k:cols]
		mat[k*cols+k] = alpha
		for i := k + 1; i < rows; i++ {
			mat[i*cols+k] = 0.0
		}
		for c := k + 1; c < cols; c++ {
			dot := 0.0
			for i := k; i < rows; i++ {
				dot += vBuf[i] * mat[i*cols+c]
			}
			scale := tau * dot
			for i := k; i < rows; i++ {
				mat[i*cols+c] -= scale * vBuf[i]
			}
		}

		// Accumulate Q = Q * H from the right: Q[:, k:rows] -= tau * (Q[:, k:rows] * v) * v^T
		if qOut != nil {
			for r := 0; r < rows; r++ {
				dot := 0.0
				for i := k; i < rows; i++ {
					dot += qOut[r*rows+i] * vBuf[i]
				}
				scale := tau * dot
				for i := k; i < rows; i++ {
					qOut[r*rows+i] -= scale * vBuf[i]
				}
			}
		}

		// Apply H from the left to rhs[k:rows]
		if rhs != nil {
			dot := 0.0
			for i := k; i < rows; i++ {
				dot += vBuf[i] * rhs[i]
			}
			scale := tau * dot
			for i := k; i < rows; i++ {
				rhs[i] -= scale * vBuf[i]
			}
		}
	}
	return true
}

// solveUpperTri solves R * x = rhs where R is k x k upper triangular stored in top-left of mat (stride cols)
func solveUpperTri(mat []float64, cols, k int, rhs []float64, x []float64) bool {
	for i := k - 1; i >= 0; i-- {
		sum := rhs[i]
		for j := i + 1; j < k; j++ {
			sum -= mat[i*cols+j] * x[j]
		}
		diag := mat[i*cols+i]
		if math.Abs(diag) < 1e-14 {
			return false
		}
		x[i] = sum / diag
	}
	return true
}

// solveLowerTriFromUpperT solves R^T * y = rhs where R is k x k upper triangular stored in mat (stride cols)
func solveLowerTriFromUpperT(mat []float64, cols, k int, rhs []float64, y []float64) bool {
	for i := 0; i < k; i++ {
		sum := rhs[i]
		for j := 0; j < i; j++ {
			sum -= mat[j*cols+i] * y[j]
		}
		diag := mat[i*cols+i]
		if math.Abs(diag) < 1e-14 {
			return false
		}
		y[i] = sum / diag
	}
	return true
}
