package main

LP_MAX_ROWS :: 72
LP_MAX_COLS :: 96
LP_EPS      :: 1e-9

Lp_Status :: enum i32 {
	OPTIMAL    = 0,
	INFEASIBLE = 1,
	UNBOUNDED  = 2,
	ITER_LIMIT = 3,
}

// Canonical maximization simplex tableau:
//   Row 0..m-1 : basic constraints, rhs at col `n_total`
//   Row m      : objective row: z - sum(c_j x_j) = obj_val
//                So reduced cost of maximizing c^T x is NEGATIVE in row m when improving!
//                Specifically: row m holds `-c_j` initially; entering col has `tab[m][j] < -LP_EPS`
//                and `tab[m][rhs] = obj_val`.
Lp_Tableau :: struct {
	n_vars:  i32, // original decision variables x_0 .. x_{n_vars-1}
	n_rows:  i32, // active constraints (including added cuts/bounds)
	n_cols:  i32, // total variables (original + slacks)
	basis:   [LP_MAX_ROWS]i32,
	tab:     [LP_MAX_ROWS + 1][LP_MAX_COLS + 1]f64,
	pivots:  u32,
}

g_lp_scratch: Lp_Tableau

lp_init :: proc "contextless" (lp: ^Lp_Tableau, n_vars: i32, n_rows: i32, c: []f64, a_flat: []f64, b: []f64) {
	lp.n_vars = n_vars
	lp.n_rows = n_rows
	lp.n_cols = n_vars + n_rows
	lp.pivots = 0
	rhs := lp.n_cols

	for i: i32 = 0; i <= n_rows; i += 1 {
		for j: i32 = 0; j <= rhs; j += 1 {
			lp.tab[i][j] = 0.0
		}
	}

	for i: i32 = 0; i < n_rows; i += 1 {
		for j: i32 = 0; j < n_vars; j += 1 {
			lp.tab[i][j] = a_flat[i * n_vars + j]
		}
		lp.tab[i][n_vars + i] = 1.0 // slack variable
		lp.tab[i][rhs] = b[i]
		lp.basis[i] = n_vars + i
	}

	for j: i32 = 0; j < n_vars; j += 1 {
		lp.tab[n_rows][j] = -c[j]
	}
	lp.tab[n_rows][rhs] = 0.0
}

lp_pivot :: proc "contextless" (lp: ^Lp_Tableau, prow: i32, pcol: i32) {
	rhs := lp.n_cols
	piv := lp.tab[prow][pcol]
	inv := 1.0 / piv

	for j: i32 = 0; j <= rhs; j += 1 {
		lp.tab[prow][j] *= inv
	}
	lp.tab[prow][pcol] = 1.0

	for i: i32 = 0; i <= lp.n_rows; i += 1 {
		if i == prow do continue
		fac := lp.tab[i][pcol]
		if abs_f64(fac) < 1e-15 {
			lp.tab[i][pcol] = 0.0
			continue
		}
		for j: i32 = 0; j <= rhs; j += 1 {
			lp.tab[i][j] -= fac * lp.tab[prow][j]
		}
		lp.tab[i][pcol] = 0.0
	}
	lp.basis[prow] = pcol
	lp.pivots += 1
}

// Dual Simplex: assumes dual feasibility (tab[m][j] >= -LP_EPS for all j) and restores primal feasibility (b >= 0)
lp_solve_dual :: proc "contextless" (lp: ^Lp_Tableau, max_pivots: u32) -> Lp_Status {
	rhs := lp.n_cols
	m := lp.n_rows
	for iter: u32 = 0; iter < max_pivots; iter += 1 {
		// Leaving row: most negative RHS (or Bland's rule after 120 pivots)
		prow: i32 = -1
		min_rhs: f64 = -LP_EPS
		use_bland := iter > 120
		for i: i32 = 0; i < m; i += 1 {
			val := lp.tab[i][rhs]
			if val < -LP_EPS {
				if use_bland {
					if prow < 0 || lp.basis[i] < lp.basis[prow] {
						prow = i
					}
				} else if val < min_rhs {
					min_rhs = val
					prow = i
				}
			}
		}
		if prow < 0 do return .OPTIMAL

		// Entering column: min ratio tab[m][j] / (-tab[prow][j]) over tab[prow][j] < -LP_EPS
		pcol: i32 = -1
		best_ratio: f64 = 1e300
		for j: i32 = 0; j < lp.n_cols; j += 1 {
			aij := lp.tab[prow][j]
			if aij < -LP_EPS {
				rc := lp.tab[m][j]
				if rc < 0.0 do rc = 0.0
				ratio := rc / (-aij)
				if ratio < best_ratio - 1e-12 || (abs_f64(ratio - best_ratio) <= 1e-12 && (pcol < 0 || j < pcol)) {
					best_ratio = ratio
					pcol = j
				}
			}
		}
		if pcol < 0 do return .INFEASIBLE
		lp_pivot(lp, prow, pcol)
	}
	return .ITER_LIMIT
}

// Primal Simplex: assumes primal feasibility (b >= -LP_EPS) and drives reduced costs >= 0
lp_solve_primal :: proc "contextless" (lp: ^Lp_Tableau, max_pivots: u32) -> Lp_Status {
	rhs := lp.n_cols
	m := lp.n_rows
	for iter: u32 = 0; iter < max_pivots; iter += 1 {
		pcol: i32 = -1
		min_rc: f64 = -LP_EPS
		use_bland := iter > 120
		for j: i32 = 0; j < lp.n_cols; j += 1 {
			rc := lp.tab[m][j]
			if rc < -LP_EPS {
				if use_bland {
					pcol = j
					break
				} else if rc < min_rc {
					min_rc = rc
					pcol = j
				}
			}
		}
		if pcol < 0 do return .OPTIMAL

		prow: i32 = -1
		best_ratio: f64 = 1e300
		for i: i32 = 0; i < m; i += 1 {
			aij := lp.tab[i][pcol]
			if aij > LP_EPS {
				bi := lp.tab[i][rhs]
				if bi < 0.0 do bi = 0.0
				ratio := bi / aij
				if ratio < best_ratio - 1e-12 ||
				   (abs_f64(ratio - best_ratio) <= 1e-12 && (prow < 0 || lp.basis[i] < lp.basis[prow])) {
					best_ratio = ratio
					prow = i
				}
			}
		}
		if prow < 0 do return .UNBOUNDED
		lp_pivot(lp, prow, pcol)
	}
	return .ITER_LIMIT
}

// General LP solver: handles both primal-infeasible and dual-infeasible initial tableaux
// using a two-phase auxiliary dual-feasible reduction when needed.
lp_solve :: proc "contextless" (lp: ^Lp_Tableau, max_pivots: u32) -> Lp_Status {
	rhs := lp.n_cols
	m := lp.n_rows

	// Check if already dual feasible
	dual_feas := true
	for j: i32 = 0; j < lp.n_cols; j += 1 {
		if lp.tab[m][j] < -LP_EPS {
			dual_feas = false
			break
		}
	}
	if dual_feas {
		return lp_solve_dual(lp, max_pivots)
	}

	// Check if already primal feasible
	primal_feas := true
	for i: i32 = 0; i < m; i += 1 {
		if lp.tab[i][rhs] < -LP_EPS {
			primal_feas = false
			break
		}
	}
	if primal_feas {
		return lp_solve_primal(lp, max_pivots)
	}

	// Neither primal nor dual feasible:
	// Save objective row, solve Phase-I with zero objective (which IS dual feasible!) using Dual Simplex
	saved_obj: [LP_MAX_COLS + 1]f64
	for j: i32 = 0; j <= rhs; j += 1 {
		saved_obj[j] = lp.tab[m][j]
		lp.tab[m][j] = 0.0
	}
	st1 := lp_solve_dual(lp, max_pivots)
	if st1 != .OPTIMAL do return st1

	// Restore original objective row and price out basic variables
	for j: i32 = 0; j <= rhs; j += 1 {
		lp.tab[m][j] = saved_obj[j]
	}
	for i: i32 = 0; i < m; i += 1 {
		bv := lp.basis[i]
		fac := lp.tab[m][bv]
		if abs_f64(fac) > 1e-15 {
			for j: i32 = 0; j <= rhs; j += 1 {
				lp.tab[m][j] -= fac * lp.tab[i][j]
			}
			lp.tab[m][bv] = 0.0
		}
	}
	return lp_solve_primal(lp, max_pivots)
}

// Append a new linear constraint `sum(row_coeffs[j] * x_j) <= rhs_val` to an already optimal
// tableau (eliminating basic variables) and maintain dual feasibility for Dual Simplex re-opt.
lp_add_row :: proc "contextless" (lp: ^Lp_Tableau, row_coeffs: []f64, rhs_val: f64) -> bool {
	if lp.n_rows + 1 >= LP_MAX_ROWS || lp.n_cols + 1 >= LP_MAX_COLS do return false

	old_m := lp.n_rows
	old_rhs := lp.n_cols
	new_slack := old_rhs
	new_rhs := old_rhs + 1

	// Shift RHS column right by 1 across all existing rows + objective row
	for i: i32 = 0; i <= old_m; i += 1 {
		lp.tab[i][new_rhs] = lp.tab[i][old_rhs]
		lp.tab[i][new_slack] = 0.0
	}

	// Move objective row from old_m to old_m + 1
	for j: i32 = 0; j <= new_rhs; j += 1 {
		lp.tab[old_m + 1][j] = lp.tab[old_m][j]
		lp.tab[old_m][j] = 0.0
	}

	// Fill new constraint row at index old_m
	for j: i32 = 0; j < i32(len(row_coeffs)) && j < old_rhs; j += 1 {
		lp.tab[old_m][j] = row_coeffs[j]
	}
	lp.tab[old_m][new_slack] = 1.0
	lp.tab[old_m][new_rhs] = rhs_val

	// Eliminate current basic variables from the new row
	for i: i32 = 0; i < old_m; i += 1 {
		bv := lp.basis[i]
		fac := lp.tab[old_m][bv]
		if abs_f64(fac) > 1e-15 {
			for j: i32 = 0; j <= new_rhs; j += 1 {
				lp.tab[old_m][j] -= fac * lp.tab[i][j]
			}
			lp.tab[old_m][bv] = 0.0
		}
	}

	lp.basis[old_m] = new_slack
	lp.n_rows = old_m + 1
	lp.n_cols = old_rhs + 1
	return true
}

lp_extract_x :: proc "contextless" (lp: ^Lp_Tableau, out_x: []f64) {
	for j: i32 = 0; j < lp.n_vars; j += 1 {
		out_x[j] = 0.0
	}
	rhs := lp.n_cols
	for i: i32 = 0; i < lp.n_rows; i += 1 {
		bv := lp.basis[i]
		if bv < lp.n_vars {
			v := lp.tab[i][rhs]
			if v < 0.0 && v > -1e-7 do v = 0.0
			out_x[bv] = v
		}
	}
}

lp_obj :: proc "contextless" (lp: ^Lp_Tableau) -> f64 {
	return lp.tab[lp.n_rows][lp.n_cols]
}

// Independently verify primal feasibility, dual feasibility, and strong duality c^T x == b^T y
lp_verify_primal_dual :: proc "contextless" (
	lp: ^Lp_Tableau,
	n_vars: i32,
	n_rows: i32,
	c: []f64,
	a_flat: []f64,
	b: []f64,
) -> bool {
	x: [LP_MAX_COLS]f64
	lp_extract_x(lp, x[:n_vars])

	primal_obj := 0.0
	for j: i32 = 0; j < n_vars; j += 1 {
		if x[j] < -1e-6 do return false
		primal_obj += c[j] * x[j]
	}
	for i: i32 = 0; i < n_rows; i += 1 {
		lhs := 0.0
		for j: i32 = 0; j < n_vars; j += 1 {
			lhs += a_flat[i * n_vars + j] * x[j]
		}
		if lhs > b[i] + 1e-5 do return false
	}

	// Dual variables y_i are the final objective-row entries under the initial slack columns
	dual_obj := 0.0
	for i: i32 = 0; i < n_rows; i += 1 {
		yi := lp.tab[lp.n_rows][n_vars + i]
		if yi < -1e-5 do return false
		dual_obj += b[i] * yi
	}
	if abs_f64(primal_obj - dual_obj) > 1e-4 do return false
	if abs_f64(primal_obj - lp_obj(lp)) > 1e-4 do return false
	return true
}

run_simplex_lp_suite :: proc "contextless" (h_in: u64) -> (u64, bool) {
	h := h_in
	lp := &g_lp_scratch
	rng: u64 = 0x51A91E40CAFEBABE

	c: [LP_MAX_COLS]f64
	b: [LP_MAX_ROWS]f64
	a: [LP_MAX_ROWS * LP_MAX_COLS]f64

	// LP 1: 20-var, 16-constraint Blending & Production LP (Primal Simplex)
	{
		NV :: 20
		NR :: 16
		for j: i32 = 0; j < NV; j += 1 {
			c[j] = 10.0 + f64(splitmix64(&rng) % 45)
		}
		for i: i32 = 0; i < NR; i += 1 {
			b[i] = 80.0 + f64(splitmix64(&rng) % 120)
			for j: i32 = 0; j < NV; j += 1 {
				a[i * NV + j] = f64(1 + (splitmix64(&rng) % 9))
			}
		}
		lp_init(lp, NV, NR, c[:NV], a[:NR * NV], b[:NR])
		if lp_solve(lp, 1000) != .OPTIMAL do return 0xDEAD2001, false
		if !lp_verify_primal_dual(lp, NV, NR, c[:NV], a[:NR * NV], b[:NR]) do return 0xDEAD2002, false
		h = fnv1a_f64_quant(h, lp_obj(lp))
		h = fnv1a_u64(h, u64(lp.pivots))
	}

	// LP 2: 18-var, 22-constraint Demand-Constrained Allocation LP (negative RHS -> Dual Simplex!)
	{
		NV :: 18
		NR :: 22
		for j: i32 = 0; j < NV; j += 1 {
			c[j] = 15.0 + f64(splitmix64(&rng) % 30)
		}
		// First 14 rows: resource upper bounds <=
		for i: i32 = 0; i < 14; i += 1 {
			b[i] = 140.0 + f64(splitmix64(&rng) % 100)
			for j: i32 = 0; j < NV; j += 1 {
				a[i * NV + j] = f64(splitmix64(&rng) % 7)
			}
		}
		// Next 8 rows: minimum demand constraints -sum(a_ij x_j) <= -d_i (guaranteed feasible)
		for i: i32 = 14; i < NR; i += 1 {
			b[i] = -f64(12 + (splitmix64(&rng) % 15))
			for j: i32 = 0; j < NV; j += 1 {
				a[i * NV + j] = -f64(1 + (splitmix64(&rng) % 5))
			}
		}
		lp_init(lp, NV, NR, c[:NV], a[:NR * NV], b[:NR])
		if lp_solve(lp, 1500) != .OPTIMAL do return 0xDEAD2003, false
		if !lp_verify_primal_dual(lp, NV, NR, c[:NV], a[:NR * NV], b[:NR]) do return 0xDEAD2004, false
		h = fnv1a_f64_quant(h, lp_obj(lp))
		h = fnv1a_u64(h, u64(lp.pivots))

		// Add 3 dynamic cutting-plane rows and re-optimize incrementally via Dual Simplex!
		cut: [LP_MAX_COLS]f64
		for k: i32 = 0; k < 3; k += 1 {
			for j: i32 = 0; j < NV; j += 1 {
				cut[j] = ((j + k) % 3 == 0) ? 1.0 : 0.0
			}
			if !lp_add_row(lp, cut[:NV], 18.0 + f64(k) * 4.0) do return 0xDEAD2005, false
			if lp_solve_dual(lp, 1000) != .OPTIMAL do return 0xDEAD2006, false
			h = fnv1a_f64_quant(h, lp_obj(lp))
		}
	}

	return h, true
}
