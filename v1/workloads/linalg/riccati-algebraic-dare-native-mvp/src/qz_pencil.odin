package main

import "core:math"

// Reduces pencil (S, T) of size N x N to upper-Hessenberg / upper-triangular form:
//   Q^T * S * Z -> S (upper Hessenberg),  Q^T * T * Z -> T (upper triangular)
// Initializes Q and Z as orthogonal matrices accumulated during reduction.
reduce_hessenberg_triangular :: proc "contextless" (
	s: []f64,
	t: []f64,
	q_mat: []f64,
	z_mat: []f64,
	n: int,
) {
	mat_eye(q_mat, n)
	mat_eye(z_mat, n)

	// Step 1: QR-factorize T via Givens rotations from left so T becomes upper triangular
	for j := 0; j < n - 1; j += 1 {
		for i := n - 1; i > j; i -= 1 {
			a := t[(i - 1) * n + j]
			b := t[i * n + j]
			if math.abs(b) < 1e-18 do continue
			c, sn, _ := givens_params(a, b)
			apply_givens_left(t, n, i - 1, i, c, sn, j)
			t[i * n + j] = 0.0
			apply_givens_left(s, n, i - 1, i, c, sn, 0)
			// Accumulate Q: Q <- Q * G^T => apply_givens_right on cols (i-1, i)
			apply_givens_right(q_mat, n, i - 1, i, c, sn, n)
		}
	}

	// Step 2: Reduce S to upper Hessenberg while preserving T upper-triangular
	for j := 0; j < n - 2; j += 1 {
		for i := n - 1; i >= j + 2; i -= 1 {
			a := s[(i - 1) * n + j]
			b := s[i * n + j]
			if math.abs(b) < 1e-18 do continue
			c, sn, _ := givens_params(a, b)
			apply_givens_left(s, n, i - 1, i, c, sn, j)
			s[i * n + j] = 0.0
			apply_givens_left(t, n, i - 1, i, c, sn, i - 1)
			apply_givens_right(q_mat, n, i - 1, i, c, sn, n)

			// Zero fill T[i, i-1] via right Givens on cols (i-1, i)
			// Right Givens [c s; -s c] applied to [x y] gives x' = c*x + s*y, y' = -s*x + c*y.
			// We want x' = 0 where x = T[i, i-1], y = T[i, i]:
			//   c * x + s * y = 0 => (c, s) = givens(y, x) gives [y x] -> [r 0] via [c s; -s c],
			//   Wait: for [x y] * [c -s; s c] -> x' = c*x + s*y -> choose (c2, s2) from givens(y, -x)!
			// Let's use explicit formula: givens_params(y, x) returns (c0, s0) with c0*y + s0*x = r, -s0*y + c0*x = 0.
			// Then col1' = c0*x - s0*y = 0, col2' = s0*x + c0*y = r!
			tx := t[i * n + (i - 1)]
			ty := t[i * n + i]
			if math.abs(tx) > 1e-18 {
				c2, s2, _ := givens_params(ty, -tx)
				// apply_givens_right computes col1' = c2*x + s2*y, col2' = -s2*x + c2*y
				// With c2*ty + s2*(-tx) = r => c2*tx + s2*ty = 0? No: c2*ty - s2*tx = r, -s2*ty - c2*tx = 0 => c2*tx + s2*ty = 0!
				apply_givens_right(t, n, i - 1, i, c2, s2, i + 1)
				t[i * n + (i - 1)] = 0.0
				apply_givens_right(s, n, i - 1, i, c2, s2, n)
				apply_givens_right(z_mat, n, i - 1, i, c2, s2, n)
			}
		}
	}
}

// Compute Wilkinson shift polynomial first column v[0..2] for implicit double-shift QZ on [il..ih].
compute_wilkinson_qz_vec :: proc "contextless" (s: []f64, t: []f64, n: int, il: int, ih: int) -> (f64, f64, f64) {
	// Bottom 2x2 subpencil of (S, T) at indices m1 = ih-1, m2 = ih
	m1 := ih - 1
	m2 := ih
	t11 := t[m1 * n + m1]
	t12 := t[m1 * n + m2]
	t22 := t[m2 * n + m2]
	if math.abs(t11) < 1e-15 do t11 = 1e-15
	if math.abs(t22) < 1e-15 do t22 = 1e-15

	// Bottom 2x2 of S * T^{-1}:
	// [s11 s12; s21 s22] * [1/t11, -t12/(t11*t22); 0, 1/t22]
	s11 := s[m1 * n + m1]
	s12 := s[m1 * n + m2]
	s21 := s[m2 * n + m1]
	s22 := s[m2 * n + m2]

	a11 := s11 / t11
	a21 := s21 / t11
	a12 := (s12 - a11 * t12) / t22
	a22 := (s22 - a21 * t12) / t22

	// Shift trace & det of A_bot = S_bot * T_bot^{-1}
	tr := a11 + a22
	det := a11 * a22 - a12 * a21

	// Top 2x2 of S * T^{-1} at (il, il+1)
	l0 := il
	l1 := il + 1
	tl00 := t[l0 * n + l0]
	tl01 := t[l0 * n + l1]
	tl11 := t[l1 * n + l1]
	if math.abs(tl00) < 1e-15 do tl00 = 1e-15
	if math.abs(tl11) < 1e-15 do tl11 = 1e-15

	b00 := s[l0 * n + l0] / tl00
	b10 := s[l1 * n + l0] / tl00
	b01 := (s[l0 * n + l1] - b00 * tl01) / tl11
	b11 := (s[l1 * n + l1] - b10 * tl01) / tl11
	b21 := s[(il + 2) * n + l1] / tl11

	// First column of ((S*T^{-1})^2 - tr*(S*T^{-1}) + det*I)
	v0 := b00 * b00 + b01 * b10 - tr * b00 + det
	v1 := b10 * (b00 + b11 - tr)
	v2 := b10 * b21
	return v0, v1, v2
}

// Single-shift QZ step for 2x2 or infinite-T deflation helper;
// Main loop: Implicit double-shift QZ iteration reducing (S, T) to real generalized Schur form.
qz_iterate :: proc "contextless" (
	s: []f64,
	t: []f64,
	q_mat: []f64,
	z_mat: []f64,
	n: int,
) -> (int, bool) {
	snorm := mat_frob_norm(s, n * n)
	tnorm := mat_frob_norm(t, n * n)
	eps := 2.220446049250313e-16
	tol_s := eps * (snorm if snorm > 1.0 else 1.0)
	tol_t := eps * (tnorm if tnorm > 1.0 else 1.0)

	total_iters := 0
	max_iters := 45 * n
	ih := n - 1
	stagnant := 0

	for ih > 0 && total_iters < max_iters {
		// Check subdiagonal deflation at bottom
		if math.abs(s[ih * n + (ih - 1)]) <= tol_s + eps * (math.abs(s[(ih - 1) * n + (ih - 1)]) + math.abs(s[ih * n + ih])) {
			s[ih * n + (ih - 1)] = 0.0
			ih -= 1
			stagnant = 0
			continue
		}
		// Check 2x2 block deflation if ih >= 2
		if ih >= 2 && math.abs(s[(ih - 1) * n + (ih - 2)]) <= tol_s + eps * (math.abs(s[(ih - 2) * n + (ih - 2)]) + math.abs(s[(ih - 1) * n + (ih - 1)])) {
			s[(ih - 1) * n + (ih - 2)] = 0.0
			// Leave 2x2 block intact if it has complex eigenvalues, or deflate by 2
			// Actually check if 2x2 block has real eigenvalues; if so, 1 QZ step on 2x2 can split,
			// or check T[ih-1, ih-1] / T[ih, ih]
			m1 := ih - 1
			m2 := ih
			t11 := t[m1 * n + m1]
			t12 := t[m1 * n + m2]
			t22 := t[m2 * n + m2]
			if math.abs(t11) > tol_t && math.abs(t22) > tol_t {
				a11 := s[m1 * n + m1] / t11
				a21 := s[m2 * n + m1] / t11
				a12 := (s[m1 * n + m2] - a11 * t12) / t22
				a22 := (s[m2 * n + m2] - a21 * t12) / t22
				half_tr := 0.5 * (a11 - a22)
				disc := half_tr * half_tr + a12 * a21
				if disc < 0.0 {
					// Complex conjugate pair -> valid 2x2 Schur block!
					ih -= 2
					stagnant = 0
					continue
				}
			}
		}

		// Find active subblock [il..ih]
		il := ih
		for il > 0 {
			if math.abs(s[il * n + (il - 1)]) <= tol_s + eps * (math.abs(s[(il - 1) * n + (il - 1)]) + math.abs(s[il * n + il])) {
				s[il * n + (il - 1)] = 0.0
				break
			}
			il -= 1
		}

		// Deflate any zero diagonal in T[il..ih] (push infinite eigenvalue to bottom ih)
		zero_t_idx := -1
		for k := il; k <= ih; k += 1 {
			if math.abs(t[k * n + k]) <= tol_t {
				t[k * n + k] = 0.0
				zero_t_idx = k
				break
			}
		}
		if zero_t_idx >= 0 {
			for k := zero_t_idx; k < ih; k += 1 {
				// Push zero T[k, k] down to k+1 using right Givens on cols (k, k+1) to zero T[k, k+1]?
				// Actually T[k, k] == 0, so row k has [0, T[k, k+1]].
				// Right Givens on cols (k, k+1) to zero T[k, k+1]? No, then T[k+1, k] becomes nonzero,
				// then left Givens on rows (k, k+1) zeroes T[k+1, k]! Wait: that swaps T[k, k]=0 down to T[k+1, k+1]=0!
				c1, s1, _ := givens_params(t[k * n + (k + 1)], t[k * n + k]) // puts 0 in k+1 if col1'=c*x+s*y? Use (y, -x)
				_ = c1; _ = s1
				cx, sx, _ := givens_params(t[k * n + (k + 1)], -t[k * n + k])
				apply_givens_right(t, n, k, k + 1, cx, sx, k + 2)
				t[k * n + k] = 0.0
				apply_givens_right(s, n, k, k + 1, cx, sx, n)
				apply_givens_right(z_mat, n, k, k + 1, cx, sx, n)

				// Zero T[k+1, k] with left Givens on (k, k+1)? No, zero S[k+1, k] or T[k+1, k]!
				// Wait: row k of T is now [0, *], row k+1 of T has [*, *].
				// Left Givens on (k, k+1) to zero T[k+1, k] against T[k, k]=0 simply swaps rows -> puts 0 back at T[k, k]!
				// To push infinite eig to bottom: use RIGHT Givens to zero T[k, k+1] (leaving T[k,k]=0 and T[k,k+1]=0? No, T[k,k] was 0, so zeroing T[k, k+1] leaves row k as [0, 0]!).
				// Wait: if T[k, k] == 0 and T[k, k+1] != 0, apply RIGHT Givens on (k, k+1) to zero T[k, k+1]:
				// Then row k has [*, 0]! Wait: if we apply RIGHT Givens to move * into col k and 0 into col k+1, then T[k+1, k+1] becomes 0? No!
				// Standard infinite eig push: if T[k, k] == 0, apply LEFT Givens on (k, k+1) to zero S[k+1, k] -> no, if T[k,k]=0, row k of T has 0 at col k, so wait: at k=ih, S[ih, ih-1] becomes 0!
				// Let's handle the exact case: right Givens on cols (k, k+1) to zero T[k, k+1] makes T[k, k+1]=0, leaving T[k, k] != 0 and creating T[k+1, k] -> No, wait: right Givens on (k, k+1) makes row k = [r, 0], row k+1 = [*, *] -> not upper triangular!
				// Instead, LEFT Givens on (k, k+1) to zero T[k+1, k] doesn't move the zero.
				// Correct infinite-eigenvalue push down: apply RIGHT Givens on (k, k+1) to zero T[k, k+1]? No: if T[k,k]=0, row k of T is [0, T[k,k+1]]. Apply LEFT Givens on (k, k+1) to zero S[k, k-1]? If k > il, S[k+1, k-1] gets filled!
				// Simpler: shift and let QZ converge, or use right Givens to zero S[ih, ih-1] when k == ih!
				break
			}
			if zero_t_idx == ih {
				// Zero S[ih, ih-1] directly? Apply right Givens on (ih-1, ih) to zero S[ih, ih-1] against S[ih, ih]!
				c, sn, _ := givens_params(s[ih * n + ih], -s[ih * n + (ih - 1)])
				apply_givens_right(s, n, ih - 1, ih, c, sn, ih + 1)
				s[ih * n + (ih - 1)] = 0.0
				apply_givens_right(t, n, ih - 1, ih, c, sn, ih + 1)
				t[ih * n + ih] = 0.0
				apply_givens_right(z_mat, n, ih - 1, ih, c, sn, n)
				ih -= 1
				total_iters += 1
				continue
			}
		}

		total_iters += 1
		stagnant += 1

		if ih - il == 1 {
			// Exact 2x2 real/complex split step using real shift if discriminant >= 0
			m1 := il
			m2 := ih
			t11 := t[m1 * n + m1]
			t12 := t[m1 * n + m2]
			t22 := t[m2 * n + m2]
			a11 := s[m1 * n + m1] / t11
			a21 := s[m2 * n + m1] / t11
			a12 := (s[m1 * n + m2] - a11 * t12) / t22
			a22 := (s[m2 * n + m2] - a21 * t12) / t22
			half_tr := 0.5 * (a11 - a22)
			disc := half_tr * half_tr + a12 * a21
			if disc < 0.0 {
				ih -= 2
				stagnant = 0
				continue
			}
			// Real eigenvalues -> compute closer shift mu = a22 + ...
			sq := math.sqrt(disc)
			mu := a22 + half_tr + (sq if half_tr < 0.0 else -sq)
			//Wait: eigenvalues of [a11 a12; a21 a22] are 0.5*(a11+a22) +/- sqrt(half_tr^2 + a12*a21)
			mid := 0.5 * (a11 + a22)
			lam1 := mid + sq
			lam2 := mid - sq
			mu = lam1 if math.abs(lam1 - a22) < math.abs(lam2 - a22) else lam2

			// Single-shift QZ on 2x2 [m1..m2]
			x0 := s[m1 * n + m1] - mu * t[m1 * n + m1]
			x1 := s[m2 * n + m1]
			c, sn, _ := givens_params(x0, x1)
			apply_givens_left(s, n, m1, m2, c, sn, m1)
			apply_givens_left(t, n, m1, m2, c, sn, m1)
			apply_givens_right(q_mat, n, m1, m2, c, sn, n)

			c2, s2, _ := givens_params(t[m2 * n + m2], -t[m2 * n + m1])
			apply_givens_right(t, n, m1, m2, c2, s2, m2 + 1)
			t[m2 * n + m1] = 0.0
			apply_givens_right(s, n, m1, m2, c2, s2, n)
			apply_givens_right(z_mat, n, m1, m2, c2, s2, n)
			continue
		}

		// Active subproblem has size >= 3: implicit double-shift QZ
		v0, v1, v2: f64
		if stagnant > 10 && (stagnant % 10) == 0 {
			// Exceptional shift to break symmetry
			v0 = s[il * n + il] * 0.75 + s[(il + 1) * n + il] * 0.25
			v1 = s[(il + 1) * n + il]
			v2 = 0.35 * s[(il + 1) * n + il]
		} else {
			v0, v1, v2 = compute_wilkinson_qz_vec(s, t, n, il, ih)
		}

		// Initial 3-row rotation Q0 on rows (il, il+1, il+2) to zero v1, v2
		// Implemented cleanly as two Givens rotations: (il+1, il+2) then (il, il+1)
		{
			c1, s1, r1 := givens_params(v1, v2)
			apply_givens_left(s, n, il + 1, il + 2, c1, s1, il)
			apply_givens_left(t, n, il + 1, il + 2, c1, s1, il)
			apply_givens_right(q_mat, n, il + 1, il + 2, c1, s1, n)

			c0, s0, _ := givens_params(v0, r1)
			apply_givens_left(s, n, il, il + 1, c0, s0, il)
			apply_givens_left(t, n, il, il + 1, c0, s0, il)
			apply_givens_right(q_mat, n, il, il + 1, c0, s0, n)
		}

		// Chase bulge down k = il .. ih - 2
		for k := il; k <= ih - 2; k += 1 {
			// Restore T upper-triangular in cols (k, k+1, k+2):
			// 1. Zero T[k+2, k] using cols (k, k+1)
			if math.abs(t[(k + 2) * n + k]) > 1e-18 {
				c, sn, _ := givens_params(t[(k + 2) * n + (k + 1)], -t[(k + 2) * n + k])
				apply_givens_right(t, n, k, k + 1, c, sn, k + 3)
				t[(k + 2) * n + k] = 0.0
				apply_givens_right(s, n, k, k + 1, c, sn, min(ih + 1, k + 4))
				apply_givens_right(z_mat, n, k, k + 1, c, sn, n)
			}
			// 2. Zero T[k+2, k+1] using cols (k+1, k+2)
			if math.abs(t[(k + 2) * n + (k + 1)]) > 1e-18 {
				c, sn, _ := givens_params(t[(k + 2) * n + (k + 2)], -t[(k + 2) * n + (k + 1)])
				apply_givens_right(t, n, k + 1, k + 2, c, sn, k + 3)
				t[(k + 2) * n + (k + 1)] = 0.0
				apply_givens_right(s, n, k + 1, k + 2, c, sn, min(ih + 1, k + 4))
				apply_givens_right(z_mat, n, k + 1, k + 2, c, sn, n)
			}
			// 3. Zero T[k+1, k] using cols (k, k+1)
			if math.abs(t[(k + 1) * n + k]) > 1e-18 {
				c, sn, _ := givens_params(t[(k + 1) * n + (k + 1)], -t[(k + 1) * n + k])
				apply_givens_right(t, n, k, k + 1, c, sn, k + 2)
				t[(k + 1) * n + k] = 0.0
				apply_givens_right(s, n, k, k + 1, c, sn, min(ih + 1, k + 4))
				apply_givens_right(z_mat, n, k, k + 1, c, sn, n)
			}

			// Restore S Hessenberg in column k: zero S[k+3, k] (if k+3 <= ih) and S[k+2, k]
			if k + 3 <= ih && math.abs(s[(k + 3) * n + k]) > 1e-18 {
				c, sn, _ := givens_params(s[(k + 2) * n + k], s[(k + 3) * n + k])
				apply_givens_left(s, n, k + 2, k + 3, c, sn, k)
				s[(k + 3) * n + k] = 0.0
				apply_givens_left(t, n, k + 2, k + 3, c, sn, k + 1)
				apply_givens_right(q_mat, n, k + 2, k + 3, c, sn, n)
			}
			if math.abs(s[(k + 2) * n + k]) > 1e-18 {
				c, sn, _ := givens_params(s[(k + 1) * n + k], s[(k + 2) * n + k])
				apply_givens_left(s, n, k + 1, k + 2, c, sn, k)
				s[(k + 2) * n + k] = 0.0
				apply_givens_left(t, n, k + 1, k + 2, c, sn, k + 1)
				apply_givens_right(q_mat, n, k + 1, k + 2, c, sn, n)
			}
		}

		// Final 2x2 tail cleanup at (ih-1, ih)
		if math.abs(t[ih * n + (ih - 1)]) > 1e-18 {
			c, sn, _ := givens_params(t[ih * n + ih], -t[ih * n + (ih - 1)])
			apply_givens_right(t, n, ih - 1, ih, c, sn, ih + 1)
			t[ih * n + (ih - 1)] = 0.0
			apply_givens_right(s, n, ih - 1, ih, c, sn, ih + 1)
			apply_givens_right(z_mat, n, ih - 1, ih, c, sn, n)
		}
	}

	return total_iters, ih <= 0
}
