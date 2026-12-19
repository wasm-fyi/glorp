package main

import "core:math"

g_ws: ExpmWorkspace
g_a: [MAT_CAP]f64
g_neg_a: [MAT_CAP]f64
g_exp_a: [MAT_CAP]f64
g_exp_neg_a: [MAT_CAP]f64
g_prod: [MAT_CAP]f64
g_eye: [MAT_CAP]f64
g_scratch: [MAT_CAP]f64

mix64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := (h ~ v) * 0x9E3779B97F4A7C15
	x = (x ~ (x >> 30)) * 0xBF58476D1CE4E5B9
	return x ~ (x >> 31)
}

quant_hash :: proc "contextless" (h: u64, val: f64, scale: f64) -> u64 {
	clean := 0.0 if val == 0.0 else val
	scaled := clean * scale
	if scaled > 9.0e15 do scaled = 9.0e15
	if scaled < -9.0e15 do scaled = -9.0e15
	q := i64(scaled + (0.5 if scaled >= 0.0 else -0.5))
	return mix64(h, transmute(u64)q)
}

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692

pure_sin :: proc "contextless" (x_in: f64) -> f64 {
	k := math.floor((x_in + PI) / TWO_PI)
	x := x_in - k * TWO_PI
	if x > PI * 0.5 {
		x = PI - x
	} else if x < -PI * 0.5 {
		x = -PI - x
	}
	x2 := x * x
	return x * (1.0 - x2 / 6.0 * (1.0 - x2 / 20.0 * (1.0 - x2 / 42.0 * (1.0 - x2 / 72.0))))
}

pure_cos :: proc "contextless" (x_in: f64) -> f64 {
	return pure_sin(x_in + PI * 0.5)
}

build_skew_symmetric :: proc "contextless" (a: []f64, n: int, scale: f64) {
	mat_zero(a, n)
	for i := 0; i < n; i += 1 {
		for j := i + 1; j < n; j += 1 {
			v := scale * pure_sin(f64(i*7 + j*13 + 3) * 0.37) / (1.0 + 0.25 * f64(j - i))
			a[i * n + j] = v
			a[j * n + i] = -v
		}
	}
}

build_ctmc_generator :: proc "contextless" (a: []f64, n: int, rate: f64) {
	mat_zero(a, n)
	for i := 0; i < n; i += 1 {
		row_sum := 0.0
		for j := 0; j < n; j += 1 {
			if i == j do continue
			dist := i - j if i > j else j - i
			if dist <= 3 {
				q := rate * (0.4 + 0.6 * math.abs(pure_cos(f64(i*11 + j*5)))) / f64(dist * dist)
				a[i * n + j] = q
				row_sum += q
			}
		}
		a[i * n + i] = -row_sum
	}
}

build_stiff_oscillator :: proc "contextless" (a: []f64, n: int) {
	mat_zero(a, n)
	for i := 0; i < n; i += 1 {
		a[i * n + i] = -0.35 - 0.15 * f64(i % 5)
		if i + 1 < n {
			a[i * n + (i + 1)] = 4.2 + 0.3 * pure_sin(f64(i))
			a[(i + 1) * n + i] = -3.8 - 0.25 * pure_cos(f64(i))
		}
		if i + 2 < n {
			a[i * n + (i + 2)] = 1.1
			a[(i + 2) * n + i] = -0.7
		}
	}
}

build_advection_diffusion :: proc "contextless" (a: []f64, n: int) {
	mat_zero(a, n)
	for i := 0; i < n; i += 1 {
		a[i * n + i] = -2.8 - 0.04 * f64(i)
		if i + 1 < n {
			a[i * n + (i + 1)] = 1.65
		}
		if i > 0 {
			a[i * n + (i - 1)] = 0.95
		}
		if i + 4 < n {
			a[i * n + (i + 4)] = 0.22
		}
	}
}

self_check :: proc "contextless" () -> u64 {
	// 1. exp(0) == I
	n0 := 12
	a0 := g_a[:n0*n0]
	e0 := g_exp_a[:n0*n0]
	eye := g_eye[:n0*n0]
	mat_zero(a0, n0)
	mat_identity(eye, n0)
	st0 := expm_pade(&g_ws, a0, e0, n0)
	if !st0.ok || mat_frob_diff(e0, eye, n0) > 1e-13 {
		return 0xDEAD0001
	}

	// 2. Skew-symmetric K -> exp(K) is orthogonal: ||exp(K) * exp(-K) - I||_F < 1e-11
	n1 := 16
	a1 := g_a[:n1*n1]
	na1 := g_neg_a[:n1*n1]
	e1 := g_exp_a[:n1*n1]
	en1 := g_exp_neg_a[:n1*n1]
	prod := g_prod[:n1*n1]
	eye1 := g_eye[:n1*n1]
	build_skew_symmetric(a1, n1, 1.8)
	mat_scale(na1, a1, -1.0, n1)
	mat_identity(eye1, n1)
	st1 := expm_pade(&g_ws, a1, e1, n1)
	st2 := expm_pade(&g_ws, na1, en1, n1)
	if !st1.ok || !st2.ok do return 0xDEAD0002
	mat_mul(prod, e1, en1, n1)
	if mat_frob_diff(prod, eye1, n1) > 1e-10 {
		return 0xDEAD0003
	}
	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	err := self_check()
	if err != 0 do return err

	acc: u64 = 14695981039346656037

	// Case 1: 24x24 skew-symmetric orthogonal generator (degree 13 + squaring)
	{
		n := 24
		a := g_a[:n*n]
		na := g_neg_a[:n*n]
		ea := g_exp_a[:n*n]
		ena := g_exp_neg_a[:n*n]
		prod := g_prod[:n*n]
		eye := g_eye[:n*n]
		build_skew_symmetric(a, n, 2.4)
		mat_scale(na, a, -1.0, n)
		mat_identity(eye, n)

		st := expm_pade(&g_ws, a, ea, n)
		stn := expm_pade(&g_ws, na, ena, n)
		if !st.ok || !stn.ok do return 0xDEAD0101
		mat_mul(prod, ea, ena, n)
		inv_err := mat_frob_diff(prod, eye, n)
		if inv_err > 1e-9 do return 0xDEAD0102

		acc = mix64(acc, u64(st.degree))
		acc = mix64(acc, u64(st.squarings))
		acc = quant_hash(acc, inv_err, 1e12)
		acc = quant_hash(acc, mat_trace(ea, n), 1e8)
		acc = quant_hash(acc, mat_frob_norm(ea, n), 1e8)
	}

	// Case 2: 32x32 continuous-time Markov chain generator P(t) = exp(Q) -> row sums == 1
	{
		n := 32
		a := g_a[:n*n]
		ea := g_exp_a[:n*n]
		build_ctmc_generator(a, n, 3.5)
		st := expm_pade(&g_ws, a, ea, n)
		if !st.ok do return 0xDEAD0201

		max_row_err := 0.0
		for i := 0; i < n; i += 1 {
			rs := 0.0
			for j := 0; j < n; j += 1 {
				rs += ea[i * n + j]
			}
			re := math.abs(rs - 1.0)
			if re > max_row_err do max_row_err = re
		}
		if max_row_err > 1e-10 do return 0xDEAD0202

		acc = mix64(acc, u64(st.degree))
		acc = mix64(acc, u64(st.squarings))
		acc = quant_hash(acc, max_row_err, 1e12)
		acc = quant_hash(acc, mat_trace(ea, n), 1e8)
		acc = quant_hash(acc, ea[0] + ea[n*n - 1], 1e9)
	}

	// Case 3: 36x36 stiff oscillatory system -> Jacobi's formula log|det(exp(A))| == tr(A)
	{
		n := 36
		a := g_a[:n*n]
		ea := g_exp_a[:n*n]
		scr := g_scratch[:n*n]
		build_stiff_oscillator(a, n)
		st := expm_pade(&g_ws, a, ea, n)
		if !st.ok do return 0xDEAD0301

		mat_copy(scr, ea, n)
		logdet, det_sign, det_ok := lu_logdet(scr, n)
		if !det_ok || det_sign < 0.5 do return 0xDEAD0302
		jacobi_err := math.abs(logdet - mat_trace(a, n))
		if jacobi_err > 1e-8 do return 0xDEAD0303

		acc = mix64(acc, u64(st.degree))
		acc = mix64(acc, u64(st.squarings))
		acc = quant_hash(acc, jacobi_err, 1e11)
		acc = quant_hash(acc, mat_frob_norm(ea, n), 1e8)
		acc = quant_hash(acc, mat_trace(ea, n), 1e8)
	}

	// Case 4: 40x40 advection-diffusion operator + small-norm degree-5/7/9 check
	{
		n := 40
		a := g_a[:n*n]
		ea := g_exp_a[:n*n]
		build_advection_diffusion(a, n)
		st := expm_pade(&g_ws, a, ea, n)
		if !st.ok do return 0xDEAD0401
		acc = mix64(acc, u64(st.degree))
		acc = mix64(acc, u64(st.squarings))
		acc = quant_hash(acc, mat_trace(ea, n), 1e8)
		acc = quant_hash(acc, mat_frob_norm(ea, n), 1e8)

		// Small scaled version to exercise degree <= 7 branch cleanly
		mat_scale(a, a, 0.04, n)
		st_small := expm_pade(&g_ws, a, ea, n)
		if !st_small.ok do return 0xDEAD0402
		acc = mix64(acc, u64(st_small.degree))
		acc = quant_hash(acc, mat_trace(ea, n), 1e8)
	}

	return acc
}
