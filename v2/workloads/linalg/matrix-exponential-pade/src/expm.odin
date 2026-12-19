package main

import "core:math"

ExpmWorkspace :: struct {
	a_scaled: [MAT_CAP]f64,
	a2:       [MAT_CAP]f64,
	a4:       [MAT_CAP]f64,
	a6:       [MAT_CAP]f64,
	a8:       [MAT_CAP]f64,
	u_mat:    [MAT_CAP]f64,
	v_mat:    [MAT_CAP]f64,
	tmp1:     [MAT_CAP]f64,
	tmp2:     [MAT_CAP]f64,
	lhs:      [MAT_CAP]f64,
	rhs:      [MAT_CAP]f64,
}

ExpmStats :: struct {
	degree:   int,
	squarings: int,
	norm1:    f64,
	ok:       bool,
}

// Higham (2005) Table 2.3 optimal theta thresholds for [m/m] Pade approximants
THETA_3  :: 1.495585217958292e-2
THETA_5  :: 2.539398330063230e-1
THETA_7  :: 9.504178996162932e-1
THETA_9  :: 2.097847961257068e0
THETA_13 :: 5.371920351148152e0

// Exact Pade [m/m] numerator/denominator coefficients (Higham 2005)
@(rodata)
PADE_B3 := [4]f64{120.0, 60.0, 12.0, 1.0}
@(rodata)
PADE_B5 := [6]f64{30240.0, 15120.0, 3360.0, 420.0, 30.0, 1.0}
@(rodata)
PADE_B7 := [8]f64{17297280.0, 8648640.0, 1995840.0, 277200.0, 25200.0, 1512.0, 56.0, 1.0}
@(rodata)
PADE_B9 := [10]f64{
	17643225600.0, 8821612800.0, 2075673600.0, 302702400.0, 30270240.0,
	2162160.0, 110880.0, 3960.0, 90.0, 1.0,
}
@(rodata)
PADE_B13 := [14]f64{
	64764752532480000.0, 32382376266240000.0, 7771770303897600.0,
	1187353796428800.0,  129060195264000.0,   10559470521600.0,
	670442572800.0,      33522128640.0,       1323241920.0,
	40840800.0,          960960.0,            16380.0,
	182.0,               1.0,
}

pade_eval_small :: proc "contextless" (ws: ^ExpmWorkspace, a: []f64, n: int, degree: int) {
	a2 := ws.a2[:n*n]
	a4 := ws.a4[:n*n]
	a6 := ws.a6[:n*n]
	a8 := ws.a8[:n*n]
	u_mat := ws.u_mat[:n*n]
	v_mat := ws.v_mat[:n*n]
	tmp1 := ws.tmp1[:n*n]

	mat_mul(a2, a, a, n)
	if degree >= 5 do mat_mul(a4, a2, a2, n)
	if degree >= 7 do mat_mul(a6, a2, a4, n)
	if degree >= 9 do mat_mul(a8, a4, a4, n)

	switch degree {
	case 3:
		mat_identity(tmp1, n)
		mat_scale(tmp1, tmp1, PADE_B3[1], n)
		mat_axpy(tmp1, PADE_B3[3], a2, n)
		mat_mul(u_mat, a, tmp1, n)

		mat_identity(v_mat, n)
		mat_scale(v_mat, v_mat, PADE_B3[0], n)
		mat_axpy(v_mat, PADE_B3[2], a2, n)
	case 5:
		mat_identity(tmp1, n)
		mat_scale(tmp1, tmp1, PADE_B5[1], n)
		mat_axpy(tmp1, PADE_B5[3], a2, n)
		mat_axpy(tmp1, PADE_B5[5], a4, n)
		mat_mul(u_mat, a, tmp1, n)

		mat_identity(v_mat, n)
		mat_scale(v_mat, v_mat, PADE_B5[0], n)
		mat_axpy(v_mat, PADE_B5[2], a2, n)
		mat_axpy(v_mat, PADE_B5[4], a4, n)
	case 7:
		mat_identity(tmp1, n)
		mat_scale(tmp1, tmp1, PADE_B7[1], n)
		mat_axpy(tmp1, PADE_B7[3], a2, n)
		mat_axpy(tmp1, PADE_B7[5], a4, n)
		mat_axpy(tmp1, PADE_B7[7], a6, n)
		mat_mul(u_mat, a, tmp1, n)

		mat_identity(v_mat, n)
		mat_scale(v_mat, v_mat, PADE_B7[0], n)
		mat_axpy(v_mat, PADE_B7[2], a2, n)
		mat_axpy(v_mat, PADE_B7[4], a4, n)
		mat_axpy(v_mat, PADE_B7[6], a6, n)
	case 9:
		mat_identity(tmp1, n)
		mat_scale(tmp1, tmp1, PADE_B9[1], n)
		mat_axpy(tmp1, PADE_B9[3], a2, n)
		mat_axpy(tmp1, PADE_B9[5], a4, n)
		mat_axpy(tmp1, PADE_B9[7], a6, n)
		mat_axpy(tmp1, PADE_B9[9], a8, n)
		mat_mul(u_mat, a, tmp1, n)

		mat_identity(v_mat, n)
		mat_scale(v_mat, v_mat, PADE_B9[0], n)
		mat_axpy(v_mat, PADE_B9[2], a2, n)
		mat_axpy(v_mat, PADE_B9[4], a4, n)
		mat_axpy(v_mat, PADE_B9[6], a6, n)
		mat_axpy(v_mat, PADE_B9[8], a8, n)
	}
}

pade_eval_13 :: proc "contextless" (ws: ^ExpmWorkspace, a: []f64, n: int) {
	a2 := ws.a2[:n*n]
	a4 := ws.a4[:n*n]
	a6 := ws.a6[:n*n]
	u_mat := ws.u_mat[:n*n]
	v_mat := ws.v_mat[:n*n]
	tmp1 := ws.tmp1[:n*n]
	tmp2 := ws.tmp2[:n*n]

	mat_mul(a2, a, a, n)
	mat_mul(a4, a2, a2, n)
	mat_mul(a6, a2, a4, n)

	// U = A * (A6 * (b13*A6 + b11*A4 + b9*A2) + b7*A6 + b5*A4 + b3*A2 + b1*I)
	mat_scale(tmp1, a6, PADE_B13[13], n)
	mat_axpy(tmp1, PADE_B13[11], a4, n)
	mat_axpy(tmp1, PADE_B13[9], a2, n)
	mat_mul(tmp2, a6, tmp1, n)
	mat_axpy(tmp2, PADE_B13[7], a6, n)
	mat_axpy(tmp2, PADE_B13[5], a4, n)
	mat_axpy(tmp2, PADE_B13[3], a2, n)
	mat_add_diag(tmp2, PADE_B13[1], n)
	mat_mul(u_mat, a, tmp2, n)

	// V = A6 * (b12*A6 + b10*A4 + b8*A2) + b6*A6 + b4*A4 + b2*A2 + b0*I
	mat_scale(tmp1, a6, PADE_B13[12], n)
	mat_axpy(tmp1, PADE_B13[10], a4, n)
	mat_axpy(tmp1, PADE_B13[8], a2, n)
	mat_mul(v_mat, a6, tmp1, n)
	mat_axpy(v_mat, PADE_B13[6], a6, n)
	mat_axpy(v_mat, PADE_B13[4], a4, n)
	mat_axpy(v_mat, PADE_B13[2], a2, n)
	mat_add_diag(v_mat, PADE_B13[0], n)
}

expm_pade :: proc "contextless" (ws: ^ExpmWorkspace, a: []f64, out_exp: []f64, n: int) -> ExpmStats {
	norm1 := mat_norm1(a, n)
	stats := ExpmStats{degree = 13, squarings = 0, norm1 = norm1, ok = true}

	if norm1 <= THETA_3 {
		stats.degree = 3
		pade_eval_small(ws, a, n, 3)
	} else if norm1 <= THETA_5 {
		stats.degree = 5
		pade_eval_small(ws, a, n, 5)
	} else if norm1 <= THETA_7 {
		stats.degree = 7
		pade_eval_small(ws, a, n, 7)
	} else if norm1 <= THETA_9 {
		stats.degree = 9
		pade_eval_small(ws, a, n, 9)
	} else {
		ratio := norm1 / THETA_13
		s := 0
		pow2 := 1.0
		if ratio > 1.0 {
			s = int(math.ceil(math.log2(ratio)))
			if s < 0 do s = 0
			for i := 0; i < s; i += 1 {
				pow2 *= 2.0
			}
		}
		stats.squarings = s
		stats.degree = 13
		a_sc := ws.a_scaled[:n*n]
		mat_scale(a_sc, a, 1.0 / pow2, n)
		pade_eval_13(ws, a_sc, n)
	}

	// Solve (V - U) * R = (V + U)
	lhs := ws.lhs[:n*n]
	rhs := ws.rhs[:n*n]
	u_mat := ws.u_mat[:n*n]
	v_mat := ws.v_mat[:n*n]

	mat_copy(lhs, v_mat, n)
	mat_axpy(lhs, -1.0, u_mat, n)
	mat_copy(rhs, v_mat, n)
	mat_axpy(rhs, 1.0, u_mat, n)

	_, lu_ok := lu_solve_multi(lhs, rhs, n)
	if !lu_ok {
		stats.ok = false
		return stats
	}

	// Repeated squaring: R <- R^2, s times
	tmp1 := ws.tmp1[:n*n]
	for i := 0; i < stats.squarings; i += 1 {
		mat_mul(tmp1, rhs, rhs, n)
		mat_copy(rhs, tmp1, n)
	}

	mat_copy(out_exp, rhs, n)
	return stats
}
