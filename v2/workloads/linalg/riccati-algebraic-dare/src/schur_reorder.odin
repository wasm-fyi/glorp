package main

import "core:math"

// Computes Householder QR of m x m matrix A (m <= 4), returning orthogonal Q (m x m).
householder_qr_small :: proc "contextless" (a_in: []f64, q_out: []f64, m: int) {
	a: [16]f64
	for i := 0; i < m * m; i += 1 {
		a[i] = a_in[i]
	}
	mat_eye(q_out, m)

	for k := 0; k < m - 1; k += 1 {
		norm_sq := 0.0
		for i := k; i < m; i += 1 {
			v := a[i * m + k]
			norm_sq += v * v
		}
		if norm_sq < 1e-30 do continue
		norm := math.sqrt(norm_sq)
		x0 := a[k * m + k]
		beta := norm if x0 <= 0.0 else -norm
		v: [4]f64
		v[0] = x0 - beta
		v_sq := v[0] * v[0]
		for i := k + 1; i < m; i += 1 {
			val := a[i * m + k]
			v[i - k] = val
			v_sq += val * val
		}
		if v_sq < 1e-30 do continue
		tau := 2.0 / v_sq

		// Apply (I - tau v v^T) from left to A[k..m-1, k..m-1]
		for col := k; col < m; col += 1 {
			dot := 0.0
			for i := k; i < m; i += 1 {
				dot += v[i - k] * a[i * m + col]
			}
			sc := tau * dot
			for i := k; i < m; i += 1 {
				a[i * m + col] -= sc * v[i - k]
			}
		}

		// Accumulate Q <- Q * (I - tau v v^T)
		for row := 0; row < m; row += 1 {
			dot := 0.0
			for i := k; i < m; i += 1 {
				dot += q_out[row * m + i] * v[i - k]
			}
			sc := tau * dot
			for i := k; i < m; i += 1 {
				q_out[row * m + i] -= sc * v[i - k]
			}
		}
	}
}

// Kågström-Poromaa / LAPACK DTGEX2 block swap of adjacent generalized Schur blocks:
// Block 1 at [k .. k+p-1] (size p in {1,2}), Block 2 at [k+p .. k+p+q-1] (size q in {1,2}).
swap_schur_blocks :: proc "contextless" (
	s: []f64,
	t: []f64,
	q_mat: []f64,
	z_mat: []f64,
	n: int,
	k: int,
	p: int,
	q: int,
) -> bool {
	m := p + q
	// Fast exact closed-form for 1x1 + 1x1 swap
	if p == 1 && q == 1 {
		a11 := s[k * n + k]
		a12 := s[k * n + (k + 1)]
		a22 := s[(k + 1) * n + (k + 1)]
		b11 := t[k * n + k]
		b12 := t[k * n + (k + 1)]
		b22 := t[(k + 1) * n + (k + 1)]

		// Right eigenvector of b22*A - a22*B for (a22, b22)
		f := b22 * a12 - a22 * b12
		g := b22 * a11 - a22 * b11
		if math.abs(f) + math.abs(g) < 1e-18 {
			return true
		}
		// Z: right Givens on cols (k, k+1) mapping x = [-f; g] to [r; 0]
		cz, sz, _ := givens_params(-f, g)
		// Apply Z from right to S, T, Z_mat (note: givens_params(-f, g) gives [cz sz; -sz cz]*[-f; g]=[r;0],
		// which corresponds to right multiplication by [cz -sz; sz cz], so col1' = cz*col1 + sz*col2?
		// Wait: [c0 c1] * [cz -sz; sz cz] = [cz*c0 + sz*c1, -sz*c0 + cz*c1] -> that IS apply_givens_right(cz, sz)!
		// Wait: (-f)*cz + g*sz != 0; we want [c0 c1]*[-f; g] -> wait: in [a11 a12]*[-f; g] = -a11*f + a12*g:
		// If col0' = c0*cz + c1*sz, then we want [cz; sz] parallel to [-f; g], so (cz, sz) = (-f, g)/r!
		// Wait: givens_params(a, b) returns c = a/r, s = b/r! YES! So c = -f/r, s = g/r!
		// Thus col0' = (-f*c0 + g*c1)/r = S * [-f; g] / r!
		apply_givens_right(s, n, k, k + 1, cz, sz, k + 2)
		apply_givens_right(t, n, k, k + 1, cz, sz, k + 2)
		apply_givens_right(z_mat, n, k, k + 1, cz, sz, n)

		// Choose left Givens Q on rows (k, k+1) using whichever of col k of S or T has larger norm
		ns := math.abs(s[k * n + k]) + math.abs(s[(k + 1) * n + k])
		nt := math.abs(t[k * n + k]) + math.abs(t[(k + 1) * n + k])
		cq, sq: f64
		if ns >= nt {
			cq, sq, _ = givens_params(s[k * n + k], s[(k + 1) * n + k])
		} else {
			cq, sq, _ = givens_params(t[k * n + k], t[(k + 1) * n + k])
		}
		apply_givens_left(s, n, k, k + 1, cq, sq, k)
		apply_givens_left(t, n, k, k + 1, cq, sq, k)
		apply_givens_right(q_mat, n, k, k + 1, cq, sq, n)
		s[(k + 1) * n + k] = 0.0
		t[(k + 1) * n + k] = 0.0
		return true
	}

	// General DTGEX2 for p, q in {1, 2} (m in {3, 4}):
	// Solve coupled Sylvester system:
	//   A11 * R - L * A22 = -A12
	//   B11 * R - L * B22 = -B12
	// Unknowns: vec(R) (p*q entries) followed by vec(L) (p*q entries), total N_eq = 2*p*q <= 8.
	pq := p * q
	neq := 2 * pq
	sys: [64]f64
	rhs: [8]f64
	for i := 0; i < neq * neq; i += 1 do sys[i] = 0.0

	// Helper indices: R(i, j) -> idx = i*q + j; L(i, j) -> idx = pq + i*q + j
	for i := 0; i < p; i += 1 {
		for j := 0; j < q; j += 1 {
			row_a := i * q + j
			row_b := pq + row_a
			rhs[row_a] = -s[(k + i) * n + (k + p + j)]
			rhs[row_b] = -t[(k + i) * n + (k + p + j)]

			for c := 0; c < p; c += 1 {
				sys[row_a * neq + (c * q + j)] += s[(k + i) * n + (k + c)]
				sys[row_b * neq + (c * q + j)] += t[(k + i) * n + (k + c)]
			}
			for r := 0; r < q; r += 1 {
				sys[row_a * neq + (pq + i * q + r)] -= s[(k + p + r) * n + (k + p + j)]
				sys[row_b * neq + (pq + i * q + r)] -= t[(k + p + r) * n + (k + p + j)]
			}
		}
	}

	if !lu_solve_rect(sys[:neq*neq], rhs[:neq], neq, 1) {
		return false
	}

	// Build M_R = [R; I_q] and M_L = [L; I_q] (stored as m x m matrices with dummy extra cols for QR)
	// Wait: householder_qr_small takes m x m; set first q cols to [R; I_q] / [L; I_q], remaining p cols to 0.
	mr: [16]f64
	ml: [16]f64
	q_loc: [16]f64
	z_loc: [16]f64
	for i := 0; i < m * m; i += 1 {
		mr[i] = 0.0
		ml[i] = 0.0
	}
	for i := 0; i < p; i += 1 {
		for j := 0; j < q; j += 1 {
			mr[i * m + j] = rhs[i * q + j]
			ml[i * m + j] = rhs[pq + i * q + j]
		}
	}
	for j := 0; j < q; j += 1 {
		mr[(p + j) * m + j] = 1.0
		ml[(p + j) * m + j] = 1.0
	}

	householder_qr_small(mr[:m*m], z_loc[:m*m], m)
	householder_qr_small(ml[:m*m], q_loc[:m*m], m)

	// Update rows k..k+m-1 from left by Q_loc^T (cols k..n-1)
	tmp_rows: [4 * MAX_2N]f64
	for cols_mat := 0; cols_mat < 2; cols_mat += 1 {
		mat := s if cols_mat == 0 else t
		for r := 0; r < m; r += 1 {
			for c := k; c < n; c += 1 {
				sum := 0.0
				for i := 0; i < m; i += 1 {
					sum += q_loc[i * m + r] * mat[(k + i) * n + c]
				}
				tmp_rows[r * n + c] = sum
			}
		}
		for r := 0; r < m; r += 1 {
			for c := k; c < n; c += 1 {
				mat[(k + r) * n + c] = tmp_rows[r * n + c]
			}
		}
	}

	// Update cols k..k+m-1 from right by Z_loc (rows 0..k+m-1 for S, T; 0..n-1 for Z_mat)
	tmp_cols: [MAX_2N * 4]f64
	apply_right_block :: proc "contextless" (mat: []f64, z_loc: []f64, n: int, k: int, m: int, row_end: int, tmp: []f64) {
		for r := 0; r < row_end; r += 1 {
			for c := 0; c < m; c += 1 {
				sum := 0.0
				for j := 0; j < m; j += 1 {
					sum += mat[r * n + (k + j)] * z_loc[j * m + c]
				}
				tmp[r * m + c] = sum
			}
		}
		for r := 0; r < row_end; r += 1 {
			for c := 0; c < m; c += 1 {
				mat[r * n + (k + c)] = tmp[r * m + c]
			}
		}
	}
	apply_right_block(s, z_loc[:m*m], n, k, m, k + m, tmp_cols[:])
	apply_right_block(t, z_loc[:m*m], n, k, m, k + m, tmp_cols[:])
	apply_right_block(z_mat, z_loc[:m*m], n, k, m, n, tmp_cols[:])

	// Update Q_mat <- Q_mat * Q_loc
	apply_right_block(q_mat, q_loc[:m*m], n, k, m, n, tmp_cols[:])

	// Re-triangularize the m x m diagonal block of T via Givens from right/left?
	// Wait: after Q_loc^T * T * Z_loc, the q x q top-left and p x p bottom-right of T might not be strictly upper triangular!
	// Specifically, for 2x2 subblocks of T, zero T[k+1, k] and T[k+q+1, k+q] via right Givens on Z_loc!
	// Zero lower-left q x p -> p x q block (rows k+q..k+m-1, cols k..k+q-1)
	for i := 0; i < p; i += 1 {
		for j := 0; j < q; j += 1 {
			s[(k + q + i) * n + (k + j)] = 0.0
			t[(k + q + i) * n + (k + j)] = 0.0
		}
	}

	// Ensure top q x q block of T is upper-triangular if q == 2
	if q == 2 && math.abs(t[(k + 1) * n + k]) > 1e-18 {
		cz, sz, _ := givens_params(t[(k + 1) * n + (k + 1)], -t[(k + 1) * n + k])
		apply_givens_right(t, n, k, k + 1, cz, sz, k + m)
		t[(k + 1) * n + k] = 0.0
		apply_givens_right(s, n, k, k + 1, cz, sz, k + m)
		apply_givens_right(z_mat, n, k, k + 1, cz, sz, n)
	}
	// Ensure bottom p x p block of T is upper-triangular if p == 2
	if p == 2 && math.abs(t[(k + q + 1) * n + (k + q)]) > 1e-18 {
		b0 := k + q
		cz, sz, _ := givens_params(t[(b0 + 1) * n + (b0 + 1)], -t[(b0 + 1) * n + b0])
		apply_givens_right(t, n, b0, b0 + 1, cz, sz, k + m)
		t[(b0 + 1) * n + b0] = 0.0
		apply_givens_right(s, n, b0, b0 + 1, cz, sz, k + m)
		apply_givens_right(z_mat, n, b0, b0 + 1, cz, sz, n)
	}
	return true
}

// Returns block size (1 or 2) at diagonal index k, and whether its generalized eigenvalues have |lambda| < 1.
classify_schur_block :: proc "contextless" (s: []f64, t: []f64, n: int, k: int) -> (int, bool) {
	if k + 1 < n && math.abs(s[(k + 1) * n + k]) > 1e-12 {
		// 2x2 block: product of squared magnitudes of eigenvalues = |det(S_2)| / |det(T_2)|
		det_s := s[k * n + k] * s[(k + 1) * n + (k + 1)] - s[k * n + (k + 1)] * s[(k + 1) * n + k]
		det_t := t[k * n + k] * t[(k + 1) * n + (k + 1)] - t[k * n + (k + 1)] * t[(k + 1) * n + k]
		// For a complex conjugate pair, |lambda|^2 = |det_s / det_t|
		is_stable := math.abs(det_s) < math.abs(det_t)
		return 2, is_stable
	}
	// 1x1 block: |lambda| < 1 <=> |S[k,k]| < |T[k,k]|
	is_stable := math.abs(s[k * n + k]) < math.abs(t[k * n + k])
	return 1, is_stable
}

// Reorders generalized Schur pencil (S, T) so all stable (|lambda| < 1) eigenvalues
// occupy the top-left n_stable x n_stable subblock, updating Q and Z.
reorder_stable_subspace :: proc "contextless" (
	s: []f64,
	t: []f64,
	q_mat: []f64,
	z_mat: []f64,
	dim: int,
) -> (int, bool) {
	// Collect and bubble each stable block to its target position `next_pos`
	next_pos := 0
	for next_pos < dim {
		// Find the first stable block at or after `next_pos`
		found := -1
		found_sz := 1
		pos := next_pos
		for pos < dim {
			sz, stable := classify_schur_block(s, t, dim, pos)
			if stable {
				found = pos
				found_sz = sz
				break
			}
			pos += sz
		}
		if found < 0 do break

		// Bubble block at `found` (size `found_sz`) up to `next_pos`
		cur := found
		for cur > next_pos {
			// Find the block immediately preceding `cur`
			prev := next_pos
			prev_sz := 1
			scan := next_pos
			for scan < cur {
				sz, _ := classify_schur_block(s, t, dim, scan)
				prev = scan
				prev_sz = sz
				scan += sz
			}
			if !swap_schur_blocks(s, t, q_mat, z_mat, dim, prev, prev_sz, found_sz) {
				return next_pos, false
			}
			cur = prev
		}
		next_pos += found_sz
	}
	return next_pos, true
}
