package main

Hager_Result :: struct {
	norm1:         f64,
	inv_norm1_est: f64,
	kappa1_est:    f64,
	iters:         int,
}

Hager_Workspace :: struct {
	a:   [MAX_N * MAX_N]f64,
	lu:  Lu_Factors,
	x:   [MAX_N]f64,
	w:   [MAX_N]f64,
	xi:  [MAX_N]f64,
	z:   [MAX_N]f64,
	e:   [MAX_N]f64,
	col: [MAX_N]f64,
}

// Hager (1984) / Higham (1988) 1-norm condition number estimator
// Estimates ||A^-1||_1 via convex dual ascent on ||A^-1 x||_1 over {x : ||x||_1 <= 1}
hager_higham_estimate :: proc "contextless" (ws: ^Hager_Workspace, n: int) -> (Hager_Result, bool) {
	res: Hager_Result
	res.norm1 = matrix_norm1(ws.a[:n*n], n)

	if !lu_factor(&ws.lu, ws.a[:n*n], n) {
		return res, false
	}

	inv_n := 1.0 / f64(n)
	for i in 0 ..< n {
		ws.x[i] = inv_n
	}

	est_old := 0.0
	last_j := -1
	k_max := 6

	for iter in 0 ..< k_max {
		lu_solve(&ws.lu, ws.x[:n], ws.w[:n])

		est := 0.0
		for i in 0 ..< n {
			est += abs_f64(ws.w[i])
		}

		if iter > 0 && est <= est_old {
			est = est_old
			res.inv_norm1_est = est
			res.iters = iter
			break
		}
		est_old = est
		res.inv_norm1_est = est
		res.iters = iter + 1

		for i in 0 ..< n {
			ws.xi[i] = ws.w[i] >= 0.0 ? 1.0 : -1.0
		}

		lu_solve_transpose(&ws.lu, ws.xi[:n], ws.z[:n])

		j_max := 0
		z_max := abs_f64(ws.z[0])
		z_dot_x := ws.z[0] * ws.x[0]
		for j in 1 ..< n {
			az := abs_f64(ws.z[j])
			if az > z_max {
				z_max = az
				j_max = j
			}
			z_dot_x += ws.z[j] * ws.x[j]
		}

		if z_max <= z_dot_x || j_max == last_j {
			break
		}
		last_j = j_max

		for i in 0 ..< n {
			ws.x[i] = 0.0
		}
		ws.x[j_max] = 1.0
	}

	res.kappa1_est = res.norm1 * res.inv_norm1_est
	return res, true
}

// Exact ||A^-1||_1 by solving A * col_j = e_j for all j (used to verify estimator lower bound)
exact_inv_norm1 :: proc "contextless" (ws: ^Hager_Workspace, n: int) -> f64 {
	max_col := 0.0
	for j in 0 ..< n {
		for i in 0 ..< n {
			ws.e[i] = i == j ? 1.0 : 0.0
		}
		lu_solve(&ws.lu, ws.e[:n], ws.col[:n])
		sum := 0.0
		for i in 0 ..< n {
			sum += abs_f64(ws.col[i])
		}
		if sum > max_col {
			max_col = sum
		}
	}
	return max_col
}
