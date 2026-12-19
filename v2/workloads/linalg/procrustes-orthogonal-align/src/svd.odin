package main

import "core:math"

// One-sided Jacobi SVD on square d x d matrix A (stored column-major in u_cols, d columns of length d).
// Produces U (col-major d x d), sigma (length d, descending), V (col-major d x d), such that A = U * diag(sigma) * V^T.
jacobi_svd_square :: proc "contextless" (
	a_col_major: []f64,
	u_cols: []f64,
	sigma: []f64,
	v_cols: []f64,
	d: int,
	max_sweeps: int,
) {
	dd := d * d
	for i := 0; i < dd; i += 1 {
		u_cols[i] = a_col_major[i]
		v_cols[i] = 0.0
	}
	for j := 0; j < d; j += 1 {
		v_cols[j * d + j] = 1.0
	}

	for sweep := 0; sweep < max_sweeps; sweep += 1 {
		converged := true
		for p := 0; p < d - 1; p += 1 {
			up := u_cols[p*d : (p+1)*d]
			vp := v_cols[p*d : (p+1)*d]
			for q := p + 1; q < d; q += 1 {
				uq := u_cols[q*d : (q+1)*d]
				vq := v_cols[q*d : (q+1)*d]
				app := simd_norm2_sq(up, d)
				aqq := simd_norm2_sq(uq, d)
				apq := simd_dot(up, uq, d)
				tol := 1e-14 * math.sqrt(app * aqq)
				if math.abs(apq) > tol && math.abs(apq) > 1e-30 {
					converged = false
					tau := (aqq - app) / (2.0 * apq)
					abs_tau := math.abs(tau)
					t := 1.0 / (abs_tau + math.sqrt(1.0 + tau * tau))
					if tau < 0.0 do t = -t
					c := 1.0 / math.sqrt(1.0 + t * t)
					s := t * c
					simd_givens(up, uq, c, -s, d)
					simd_givens(vp, vq, c, -s, d)
				}
			}
		}
		if converged do break
	}

	for j := 0; j < d; j += 1 {
		uj := u_cols[j*d : (j+1)*d]
		nrm := math.sqrt(simd_norm2_sq(uj, d))
		sigma[j] = nrm
		if nrm > 1e-15 {
			simd_scale(uj, 1.0 / nrm, d)
		} else {
			for i := 0; i < d; i += 1 {
				uj[i] = 1.0 if i == j else 0.0
			}
		}
	}

	// Sort descending by singular value
	for i := 0; i < d - 1; i += 1 {
		best := i
		for j := i + 1; j < d; j += 1 {
			if sigma[j] > sigma[best] do best = j
		}
		if best != i {
			sigma[i], sigma[best] = sigma[best], sigma[i]
			for r := 0; r < d; r += 1 {
				u_cols[i*d+r], u_cols[best*d+r] = u_cols[best*d+r], u_cols[i*d+r]
				v_cols[i*d+r], v_cols[best*d+r] = v_cols[best*d+r], v_cols[i*d+r]
			}
		}
	}
}

// Determinant of d x d matrix via partial-pivoting LU (uses scratch buffer of size d*d).
mat_det :: proc "contextless" (m: []f64, scratch: []f64, d: int) -> f64 {
	for i := 0; i < d * d; i += 1 {
		scratch[i] = m[i]
	}
	det := 1.0
	for k := 0; k < d; k += 1 {
		p_row := k
		max_val := math.abs(scratch[k * d + k])
		for i := k + 1; i < d; i += 1 {
			v := math.abs(scratch[i * d + k])
			if v > max_val {
				max_val = v
				p_row = i
			}
		}
		if max_val < 1e-18 do return 0.0
		if p_row != k {
			det = -det
			for j := 0; j < d; j += 1 {
				scratch[k*d+j], scratch[p_row*d+j] = scratch[p_row*d+j], scratch[k*d+j]
			}
		}
		piv := scratch[k * d + k]
		det *= piv
		inv_piv := 1.0 / piv
		for i := k + 1; i < d; i += 1 {
			mult := scratch[i * d + k] * inv_piv
			for j := k + 1; j < d; j += 1 {
				scratch[i*d+j] -= mult * scratch[k*d+j]
			}
		}
	}
	return det
}
