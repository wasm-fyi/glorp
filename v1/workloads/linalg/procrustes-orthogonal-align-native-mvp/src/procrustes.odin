package main

import "core:math"

ProcrustesWorkspace :: struct {
	ac:       [MAX_D * MAX_N]f64,
	bc:       [MAX_D * MAX_N]f64,
	mean_a:   [MAX_D]f64,
	mean_b:   [MAX_D]f64,
	cov_col:  [MAX_D * MAX_D]f64,
	u_cols:   [MAX_D * MAX_D]f64,
	v_cols:   [MAX_D * MAX_D]f64,
	u_row:    [MAX_D * MAX_D]f64,
	v_row:    [MAX_D * MAX_D]f64,
	sigma:    [MAX_D]f64,
	scratch:  [MAX_D * MAX_D]f64,
}

AlignResult :: struct {
	rot:         [MAX_D * MAX_D]f64,
	trans:       [MAX_D]f64,
	det_raw:     f64,
	det_guarded: f64,
	ortho_err:   f64,
	rmsd:        f64,
	iso_scale:   f64,
	flipped:     bool,
}

// Solves Orthogonal Procrustes / Kabsch alignment:
//   min_{R in SO(d), t} sum_k || R * a_k + t - b_k ||^2
// Inputs a, b are stored coordinate-major: d rows of length n (each row is coordinate axis i across n points).
procrustes_kabsch_align :: proc "contextless" (
	ws: ^ProcrustesWorkspace,
	a: []f64,
	b: []f64,
	d: int,
	n: int,
) -> AlignResult {
	res: AlignResult
	inv_n := 1.0 / f64(n)

	// 1. Compute centroids & center point clouds
	for i := 0; i < d; i += 1 {
		sa := 0.0
		sb := 0.0
		off := i * n
		for k := 0; k < n; k += 1 {
			sa += a[off + k]
			sb += b[off + k]
		}
		ma := sa * inv_n
		mb := sb * inv_n
		ws.mean_a[i] = ma
		ws.mean_b[i] = mb
		for k := 0; k < n; k += 1 {
			ws.ac[off + k] = a[off + k] - ma
			ws.bc[off + k] = b[off + k] - mb
		}
	}

	// 2. Cross-covariance H = B_c * A_c^T (d x d), stored column-major for Jacobi SVD
	var_a := 0.0
	for i := 0; i < d; i += 1 {
		var_a += simd_norm2_sq(ws.ac[i*n:(i+1)*n], n)
		for j := 0; j < d; j += 1 {
			h_ij := simd_dot(ws.bc[i*n:(i+1)*n], ws.ac[j*n:(j+1)*n], n)
			ws.cov_col[j * d + i] = h_ij
		}
	}

	// 3. SVD: H = U * Sigma * V^T
	jacobi_svd_square(ws.cov_col[:d*d], ws.u_cols[:d*d], ws.sigma[:d], ws.v_cols[:d*d], d, 24)

	// Convert U, V to row-major for R = U * D * V^T
	for r := 0; r < d; r += 1 {
		for c := 0; c < d; c += 1 {
			ws.u_row[r * d + c] = ws.u_cols[c * d + r]
			ws.v_row[r * d + c] = ws.v_cols[c * d + r]
		}
	}

	// 4. Raw rotation R_0 = U * V^T and determinant guard for SO(d)
	mat_mul_ab_t(res.rot[:d*d], ws.u_row[:d*d], ws.v_row[:d*d], d)
	res.det_raw = mat_det(res.rot[:d*d], ws.scratch[:d*d], d)
	res.flipped = res.det_raw < 0.0
	if res.flipped {
		// Flip last column of U (corresponding to smallest singular value)
		for r := 0; r < d; r += 1 {
			ws.u_row[r * d + (d - 1)] = -ws.u_row[r * d + (d - 1)]
		}
		mat_mul_ab_t(res.rot[:d*d], ws.u_row[:d*d], ws.v_row[:d*d], d)
	}
	res.det_guarded = mat_det(res.rot[:d*d], ws.scratch[:d*d], d)
	res.ortho_err = mat_ortho_err(res.rot[:d*d], d)

	// Isotropic Umeyama scale factor
	sig_sum := 0.0
	for i := 0; i < d - 1; i += 1 {
		sig_sum += ws.sigma[i]
	}
	sig_sum += (-ws.sigma[d - 1] if res.flipped else ws.sigma[d - 1])
	res.iso_scale = sig_sum / (var_a if var_a > 1e-18 else 1.0)

	// 5. Optimal translation t = mean_b - R * mean_a and aligned RMSD
	for i := 0; i < d; i += 1 {
		ra := 0.0
		for j := 0; j < d; j += 1 {
			ra += res.rot[i * d + j] * ws.mean_a[j]
		}
		res.trans[i] = ws.mean_b[i] - ra
	}

	err_sq := 0.0
	for k := 0; k < n; k += 1 {
		for i := 0; i < d; i += 1 {
			pred := 0.0
			for j := 0; j < d; j += 1 {
				pred += res.rot[i * d + j] * ws.ac[j * n + k]
			}
			diff := pred - ws.bc[i * n + k]
			err_sq += diff * diff
		}
	}
	res.rmsd = math.sqrt(err_sq * inv_n)
	return res
}
