package main

import "core:math"

DareWorkspace :: struct {
	s_orig:  [CAP_2N]f64,
	t_orig:  [CAP_2N]f64,
	s_schur: [CAP_2N]f64,
	t_schur: [CAP_2N]f64,
	q_mat:   [CAP_2N]f64,
	z_mat:   [CAP_2N]f64,
	g_mat:   [MAX_N * MAX_N]f64,
	r_lu:    [MAX_M * MAX_M]f64,
	bt_rhs:  [MAX_M * MAX_N]f64,
	z11_t:   [MAX_N * MAX_N]f64,
	z21_t:   [MAX_N * MAX_N]f64,
	x_sol:   [MAX_N * MAX_N]f64,
	k_gain:  [MAX_M * MAX_N]f64,
	a_cl:    [MAX_N * MAX_N]f64,
	tmp_nn:  [MAX_N * MAX_N]f64,
	tmp_nm:  [MAX_N * MAX_M]f64,
	tmp_mm:  [MAX_M * MAX_M]f64,
	tmp_mn:  [MAX_M * MAX_N]f64,
}

DareResult :: struct {
	qz_iters:      int,
	n_stable:      int,
	dare_rel_res:  f64,
	sym_err:       f64,
	ortho_err_z:   f64,
	x_trace:       f64,
	x_frob:        f64,
	k_frob:        f64,
	cl_frob:       f64,
	ok:            bool,
}

// Solves Discrete-Time Algebraic Riccati Equation:
//   X = A^T X A - A^T X B (R + B^T X B)^{-1} B^T X A + Q
// via 2n x 2n symplectic pencil (S, T) generalized Schur decomposition + stable subspace reordering.
solve_dare :: proc "contextless" (
	ws: ^DareWorkspace,
	a: []f64, // n x n
	b: []f64, // n x m
	q: []f64, // n x n
	r: []f64, // m x m
	n: int,
	m: int,
) -> DareResult {
	res: DareResult
	dim := 2 * n

	// 1. Compute G = B * R^{-1} * B^T
	mat_copy(ws.r_lu[:m*m], r[:m*m], m * m)
	for i := 0; i < m; i += 1 {
		for j := 0; j < n; j += 1 {
			ws.bt_rhs[i * n + j] = b[j * m + i] // B^T (m x n)
		}
	}
	if !lu_solve_rect(ws.r_lu[:m*m], ws.bt_rhs[:m*n], m, n) {
		return res
	}
	mat_mul_rect(ws.g_mat[:n*n], b[:n*m], ws.bt_rhs[:m*n], n, m, n)

	// 2. Assemble 2n x 2n symplectic pencil:
	//    S = [ A  0 ; -Q  I ],   T = [ I  G ; 0  A^T ]
	mat_zero(ws.s_orig[:dim*dim], dim * dim)
	mat_zero(ws.t_orig[:dim*dim], dim * dim)
	for i := 0; i < n; i += 1 {
		for j := 0; j < n; j += 1 {
			ws.s_orig[i * dim + j] = a[i * n + j]
			ws.s_orig[(n + i) * dim + j] = -q[i * n + j]
			ws.t_orig[i * dim + (n + j)] = ws.g_mat[i * n + j]
			ws.t_orig[(n + i) * dim + (n + j)] = a[j * n + i]
		}
		ws.s_orig[(n + i) * dim + (n + i)] = 1.0
		ws.t_orig[i * dim + i] = 1.0
	}

	mat_copy(ws.s_schur[:dim*dim], ws.s_orig[:dim*dim], dim * dim)
	mat_copy(ws.t_schur[:dim*dim], ws.t_orig[:dim*dim], dim * dim)

	// 3. Hessenberg-triangular reduction + Implicit QZ iteration
	reduce_hessenberg_triangular(ws.s_schur[:dim*dim], ws.t_schur[:dim*dim], ws.q_mat[:dim*dim], ws.z_mat[:dim*dim], dim)
	qz_iters, qz_ok := qz_iterate(ws.s_schur[:dim*dim], ws.t_schur[:dim*dim], ws.q_mat[:dim*dim], ws.z_mat[:dim*dim], dim)
	res.qz_iters = qz_iters
	if !qz_ok do return res

	// 4. Reorder generalized Schur blocks so |lambda| < 1 occupy top-left n x n block
	n_stable, re_ok := reorder_stable_subspace(ws.s_schur[:dim*dim], ws.t_schur[:dim*dim], ws.q_mat[:dim*dim], ws.z_mat[:dim*dim], dim)
	res.n_stable = n_stable
	if !re_ok || n_stable != n do return res

	// Verify Z orthogonality
	ortho_sq := 0.0
	for i := 0; i < dim; i += 1 {
		for j := 0; j < dim; j += 1 {
			dot := 0.0
			for k := 0; k < dim; k += 1 {
				dot += ws.z_mat[k * dim + i] * ws.z_mat[k * dim + j]
			}
			d := dot - (1.0 if i == j else 0.0)
			ortho_sq += d * d
		}
	}
	res.ortho_err_z = math.sqrt(ortho_sq)

	// 5. Solve X * Z11 = Z21  <=>  Z11^T * X^T = Z21^T
	for i := 0; i < n; i += 1 {
		for j := 0; j < n; j += 1 {
			ws.z11_t[i * n + j] = ws.z_mat[j * dim + i]
			ws.z21_t[i * n + j] = ws.z_mat[(n + j) * dim + i]
		}
	}
	if !lu_solve_rect(ws.z11_t[:n*n], ws.z21_t[:n*n], n, n) {
		return res
	}
	// X = (X_raw + X_raw^T) / 2, and measure symmetry asymmetry
	sym_sq := 0.0
	for i := 0; i < n; i += 1 {
		for j := 0; j < n; j += 1 {
			xij := ws.z21_t[j * n + i]
			xji := ws.z21_t[i * n + j]
			d := xij - xji
			sym_sq += d * d
			ws.x_sol[i * n + j] = 0.5 * (xij + xji)
		}
	}
	res.sym_err = math.sqrt(sym_sq)

	// 6. Compute LQR gain K = (R + B^T X B)^{-1} B^T X A and closed-loop A_cl = A - B K
	// tmp_nm = X * B (n x m)
	mat_mul_rect(ws.tmp_nm[:n*m], ws.x_sol[:n*n], b[:n*m], n, n, m)
	// tmp_mm = R + B^T * X * B (m x m)
	mat_mul_at_b(ws.tmp_mm[:m*m], b[:n*m], ws.tmp_nm[:n*m], m, n, m)
	for i := 0; i < m * m; i += 1 {
		ws.tmp_mm[i] += r[i]
	}
	// tmp_mn = B^T * X * A (m x n) = (X * B)^T * A
	mat_mul_at_b(ws.tmp_mn[:m*n], ws.tmp_nm[:n*m], a[:n*n], m, n, n)
	mat_copy(ws.k_gain[:m*n], ws.tmp_mn[:m*n], m * n)
	if !lu_solve_rect(ws.tmp_mm[:m*m], ws.k_gain[:m*n], m, n) {
		return res
	}

	// A_cl = A - B * K
	mat_mul_rect(ws.a_cl[:n*n], b[:n*m], ws.k_gain[:m*n], n, m, n)
	for i := 0; i < n * n; i += 1 {
		ws.a_cl[i] = a[i] - ws.a_cl[i]
	}

	// 7. Verify exact DARE residual:
	//    X_rhs = A^T X A - (B^T X A)^T K + Q
	//    Wait: (A^T X B) (R + B^T X B)^{-1} (B^T X A) = (B^T X A)^T * K!
	// tmp_nn = X * A (n x n)
	mat_mul_rect(ws.tmp_nn[:n*n], ws.x_sol[:n*n], a[:n*n], n, n, n)
	// a_cl reuse temporarily? Wait, compute X_rhs in z11_t
	mat_mul_at_b(ws.z11_t[:n*n], a[:n*n], ws.tmp_nn[:n*n], n, n, n) // A^T X A
	mat_mul_at_b(ws.z21_t[:n*n], ws.tmp_mn[:m*n], ws.k_gain[:m*n], n, m, n) // (B^T X A)^T K

	res_sq := 0.0
	for i := 0; i < n * n; i += 1 {
		rhs_i := ws.z11_t[i] - ws.z21_t[i] + q[i]
		diff := ws.x_sol[i] - rhs_i
		res_sq += diff * diff
	}
	res.x_frob = mat_frob_norm(ws.x_sol[:n*n], n * n)
	res.dare_rel_res = math.sqrt(res_sq) / (res.x_frob if res.x_frob > 1.0 else 1.0)
	res.k_frob = mat_frob_norm(ws.k_gain[:m*n], m * n)
	res.cl_frob = mat_frob_norm(ws.a_cl[:n*n], n * n)
	tr := 0.0
	for i := 0; i < n; i += 1 {
		tr += ws.x_sol[i * n + i]
	}
	res.x_trace = tr
	res.ok = true
	return res
}
