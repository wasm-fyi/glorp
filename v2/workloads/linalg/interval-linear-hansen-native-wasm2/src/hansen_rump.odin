package main

MAX_N :: 36

IntervalWorkspace :: struct {
	A:        [MAX_N * MAX_N]Interval,
	b:        [MAX_N]Interval,
	A_mid:    [MAX_N * MAX_N]f64,
	R:        [MAX_N * MAX_N]f64,
	C:        [MAX_N * MAX_N]Interval,
	x_mid:    [MAX_N]f64,
	b_mid:    [MAX_N]f64,
	r_iv:     [MAX_N]Interval,
	z_iv:     [MAX_N]Interval,
	x_old:    [MAX_N]Interval,
	y_new:    [MAX_N]Interval,
	x_out:    [MAX_N]Interval,
	// Scratch for point LU solver and Hansen interval Gauss elimination
	lu_mat:   [MAX_N * MAX_N]f64,
	lu_rhs:   [MAX_N]f64,
	pt_x:     [MAX_N]f64,
	h_mat:    [MAX_N * MAX_N]Interval,
	h_rhs:    [MAX_N]Interval,
	h_out:    [MAX_N]Interval,
}

// Compute floating-point approximate inverse R ~= A_mid^-1 via Gauss-Jordan with partial pivoting
invert_f64 :: proc "contextless" (n: int, A_in: []f64, R_out: []f64, scratch: []f64) -> bool {
	for i := 0; i < n; i += 1 {
		for j := 0; j < n; j += 1 {
			scratch[i*n+j] = A_in[i*n+j]
			R_out[i*n+j] = (i == j) ? 1.0 : 0.0
		}
	}

	for k := 0; k < n; k += 1 {
		piv := k
		max_v := abs_f64(scratch[k*n+k])
		for i := k + 1; i < n; i += 1 {
			v := abs_f64(scratch[i*n+k])
			if v > max_v {
				max_v = v
				piv = i
			}
		}
		if max_v < 1e-30 {
			return false
		}
		if piv != k {
			for j := 0; j < n; j += 1 {
				tmp := scratch[k*n+j]
				scratch[k*n+j] = scratch[piv*n+j]
				scratch[piv*n+j] = tmp

				tmp_r := R_out[k*n+j]
				R_out[k*n+j] = R_out[piv*n+j]
				R_out[piv*n+j] = tmp_r
			}
		}

		inv_diag := 1.0 / scratch[k*n+k]
		for j := 0; j < n; j += 1 {
			scratch[k*n+j] *= inv_diag
			R_out[k*n+j] *= inv_diag
		}

		for i := 0; i < n; i += 1 {
			if i == k {
				continue
			}
			f := scratch[i*n+k]
			if f == 0.0 {
				continue
			}
			for j := 0; j < n; j += 1 {
				scratch[i*n+j] -= f * scratch[k*n+j]
				R_out[i*n+j] -= f * R_out[k*n+j]
			}
		}
	}
	return true
}

// Point linear system solver A*x = b via LU with partial pivoting (for KAT corner checks)
solve_point_lu :: proc "contextless" (n: int, A_in: []f64, b_in: []f64, x_out: []f64, mat: []f64, rhs: []f64) -> bool {
	for i := 0; i < n; i += 1 {
		rhs[i] = b_in[i]
		for j := 0; j < n; j += 1 {
			mat[i*n+j] = A_in[i*n+j]
		}
	}
	for k := 0; k < n; k += 1 {
		piv := k
		max_v := abs_f64(mat[k*n+k])
		for i := k + 1; i < n; i += 1 {
			v := abs_f64(mat[i*n+k])
			if v > max_v {
				max_v = v
				piv = i
			}
		}
		if max_v < 1e-30 {
			return false
		}
		if piv != k {
			for j := k; j < n; j += 1 {
				t := mat[k*n+j]
				mat[k*n+j] = mat[piv*n+j]
				mat[piv*n+j] = t
			}
			t := rhs[k]
			rhs[k] = rhs[piv]
			rhs[piv] = t
		}
		diag := mat[k*n+k]
		for i := k + 1; i < n; i += 1 {
			f := mat[i*n+k] / diag
			mat[i*n+k] = 0.0
			for j := k + 1; j < n; j += 1 {
				mat[i*n+j] -= f * mat[k*n+j]
			}
			rhs[i] -= f * rhs[k]
		}
	}
	for k := n - 1; k >= 0; k -= 1 {
		s := rhs[k]
		for j := k + 1; j < n; j += 1 {
			s -= mat[k*n+j] * x_out[j]
		}
		x_out[k] = s / mat[k*n+k]
	}
	return true
}

// Rump's verified interval linear solver (verifylss / Krawczyk-Gauss-Seidel fixed-point enclosure).
// Returns (verified, iterations). On verified==true, every A in [A] is guaranteed nonsingular
// and all solutions A^-1 * b lie strictly inside ws.x_out[0..n].
solve_rump_verifylss :: proc "contextless" (ws: ^IntervalWorkspace, n: int) -> (bool, int) {
	for i := 0; i < n; i += 1 {
		ws.b_mid[i] = iv_mid(ws.b[i])
		for j := 0; j < n; j += 1 {
			ws.A_mid[i*n+j] = iv_mid(ws.A[i*n+j])
		}
	}

	if !invert_f64(n, ws.A_mid[:], ws.R[:], ws.lu_mat[:]) {
		return false, 0
	}

	// Approximate midpoint solution x_mid = R * b_mid
	for i := 0; i < n; i += 1 {
		s: f64 = 0.0
		for j := 0; j < n; j += 1 {
			s += ws.R[i*n+j] * ws.b_mid[j]
		}
		ws.x_mid[i] = s
	}

	// Rigorous interval enclosure of r_iv = b - A * x_mid
	for i := 0; i < n; i += 1 {
		ax := iv_point(0.0)
		for j := 0; j < n; j += 1 {
			term := iv_scale(ws.x_mid[j], ws.A[i*n+j])
			ax = iv_add(ax, term)
		}
		ws.r_iv[i] = iv_sub(ws.b[i], ax)
	}

	// z_iv = R * r_iv
	for i := 0; i < n; i += 1 {
		s := iv_point(0.0)
		for j := 0; j < n; j += 1 {
			s = iv_add(s, iv_scale(ws.R[i*n+j], ws.r_iv[j]))
		}
		ws.z_iv[i] = s
		ws.y_new[i] = s
	}

	// Iteration matrix C = I - R * A (rigorous interval enclosure)
	for i := 0; i < n; i += 1 {
		for j := 0; j < n; j += 1 {
			ra := iv_point(0.0)
			for k := 0; k < n; k += 1 {
				ra = iv_add(ra, iv_scale(ws.R[i*n+k], ws.A[k*n+j]))
			}
			ident := (i == j) ? iv_point(1.0) : iv_point(0.0)
			ws.C[i*n+j] = iv_sub(ident, ra)
		}
	}

	verified := false
	iters := 0
	for it := 1; it <= 24; it += 1 {
		iters = it
		for i := 0; i < n; i += 1 {
			ws.x_old[i] = iv_eps_inflate(ws.y_new[i], 0.08)
			ws.y_new[i] = ws.x_old[i]
		}

		// Gauss-Seidel style Krawczyk step: y_new[i] = z_iv[i] + sum_j C[i,j] * y[j]
		for i := 0; i < n; i += 1 {
			s := ws.z_iv[i]
			for j := 0; j < n; j += 1 {
				s = iv_add(s, iv_mul(ws.C[i*n+j], ws.y_new[j]))
			}
			ws.y_new[i] = s
		}

		all_inside := true
		for i := 0; i < n; i += 1 {
			if !iv_strict_subset(ws.y_new[i], ws.x_old[i]) {
				all_inside = false
				break
			}
		}
		if all_inside {
			verified = true
			break
		}
	}

	if !verified {
		return false, iters
	}

	// Two intersection narrowing passes without inflation
	for pass := 0; pass < 2; pass += 1 {
		for i := 0; i < n; i += 1 {
			s := ws.z_iv[i]
			for j := 0; j < n; j += 1 {
				s = iv_add(s, iv_mul(ws.C[i*n+j], ws.y_new[j]))
			}
			narrowed, ok := iv_intersect(ws.y_new[i], s)
			if ok {
				ws.y_new[i] = narrowed
			}
		}
	}

	for i := 0; i < n; i += 1 {
		ws.x_out[i] = iv_add(iv_point(ws.x_mid[i]), ws.y_new[i])
	}
	return true, iters
}

// Hansen's preconditioned interval Gaussian elimination on R*[A]*x = R*[b]
solve_hansen_igauss :: proc "contextless" (ws: ^IntervalWorkspace, n: int) -> bool {
	// Precondition: h_mat = R * A, h_rhs = R * b (reusing ws.R already computed)
	for i := 0; i < n; i += 1 {
		rb := iv_point(0.0)
		for k := 0; k < n; k += 1 {
			rb = iv_add(rb, iv_scale(ws.R[i*n+k], ws.b[k]))
		}
		ws.h_rhs[i] = rb
		for j := 0; j < n; j += 1 {
			ra := iv_point(0.0)
			for k := 0; k < n; k += 1 {
				ra = iv_add(ra, iv_scale(ws.R[i*n+k], ws.A[k*n+j]))
			}
			ws.h_mat[i*n+j] = ra
		}
	}

	// Interval Gaussian elimination without pivoting (preconditioned matrix is near I)
	for k := 0; k < n; k += 1 {
		diag := ws.h_mat[k*n+k]
		if diag.lo <= 0.0 && diag.hi >= 0.0 {
			return false
		}
		for i := k + 1; i < n; i += 1 {
			mult, ok := iv_div(ws.h_mat[i*n+k], diag)
			if !ok {
				return false
			}
			ws.h_mat[i*n+k] = iv_point(0.0)
			for j := k + 1; j < n; j += 1 {
				ws.h_mat[i*n+j] = iv_sub(ws.h_mat[i*n+j], iv_mul(mult, ws.h_mat[k*n+j]))
			}
			ws.h_rhs[i] = iv_sub(ws.h_rhs[i], iv_mul(mult, ws.h_rhs[k]))
		}
	}

	for k := n - 1; k >= 0; k -= 1 {
		s := ws.h_rhs[k]
		for j := k + 1; j < n; j += 1 {
			s = iv_sub(s, iv_mul(ws.h_mat[k*n+j], ws.h_out[j]))
		}
		res, ok := iv_div(s, ws.h_mat[k*n+k])
		if !ok {
			return false
		}
		ws.h_out[k] = res
	}
	return true
}
