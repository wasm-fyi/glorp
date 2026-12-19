package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

fnv1a64_f64 :: proc "contextless" (h: u64, v: f64) -> u64 {
	q := i64(v * 1_000_000_000.0 + (v >= 0.0 ? 0.5 : -0.5))
	return fnv1a64_u64(h, u64(q))
}

// 1. f(x) = 1 / sqrt(x) on [0, 1] -> exact 2.0
f_inv_sqrt :: proc "contextless" (x, dl, dr, p: f64) -> f64 {
	return 1.0 / de_sqrt(dl)
}

// 2. f(x) = ln(x) / sqrt(x) on [0, 1] -> exact -4.0
f_log_inv_sqrt :: proc "contextless" (x, dl, dr, p: f64) -> f64 {
	return de_log(dl) / de_sqrt(dl)
}

// 3. f(x) = 1 / sqrt(1 - x^2) on [-1, 1] -> exact pi
f_chebyshev :: proc "contextless" (x, dl, dr, p: f64) -> f64 {
	// 1 - x^2 = (1 + x)*(1 - x) = dl * dr
	return 1.0 / de_sqrt(dl * dr)
}

// 4. Beta integral x^(-2/3) * (1 - x)^(-1/3) on [0, 1] -> exact 2*pi/sqrt(3)
f_beta_third :: proc "contextless" (x, dl, dr, p: f64) -> f64 {
	return de_pow(dl, -2.0 / 3.0) * de_pow(dr, -1.0 / 3.0)
}

// 5. Log-product ln(x) * ln(1 - x) on [0, 1] -> exact 2 - pi^2/6
f_log_prod :: proc "contextless" (x, dl, dr, p: f64) -> f64 {
	return de_log(dl) * de_log(dr)
}

// 6. Parametric algebraic endpoint singularity x^(-alpha) * (1 - x)^(-beta) * cos(p*x)
f_sing_osc :: proc "contextless" (x, dl, dr, p: f64) -> f64 {
	return de_pow(dl, -0.65) * de_pow(dr, -0.45) * de_cos(p * x)
}

// 7. Interior-weighted endpoint log singularity (1 - x)^(-0.5) * exp(-p*x)
f_exp_sing :: proc "contextless" (x, dl, dr, p: f64) -> f64 {
	return de_exp(-p * x) / de_sqrt(dr)
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	init_tanh_sinh_table()
	digest: u64 = 0xcbf29ce484222325

	// Analytic verification tests
	r1 := tanh_sinh_integrate(f_inv_sqrt, 0.0, 0.0, 1.0, 1.0e-11, 7)
	if !r1.converged || de_abs(r1.value - 2.0) > 1.0e-10 do return 0xDEAD0001
	digest = fnv1a64_f64(digest, r1.value)

	r2 := tanh_sinh_integrate(f_log_inv_sqrt, 0.0, 0.0, 1.0, 1.0e-11, 7)
	if !r2.converged || de_abs(r2.value - (-4.0)) > 1.0e-9 do return 0xDEAD0002
	digest = fnv1a64_f64(digest, r2.value)

	r3 := tanh_sinh_integrate(f_chebyshev, 0.0, -1.0, 1.0, 1.0e-11, 7)
	if !r3.converged || de_abs(r3.value - PI) > 1.0e-10 do return 0xDEAD0003
	digest = fnv1a64_f64(digest, r3.value)

	r4 := tanh_sinh_integrate(f_beta_third, 0.0, 0.0, 1.0, 1.0e-10, 7)
	exact_beta := (2.0 * PI) / de_sqrt(3.0)
	if !r4.converged || de_abs(r4.value - exact_beta) > 1.0e-9 do return 0xDEAD0004
	digest = fnv1a64_f64(digest, r4.value)

	r5 := tanh_sinh_integrate(f_log_prod, 0.0, 0.0, 1.0, 1.0e-11, 7)
	exact_lp := 2.0 - (PI * PI) / 6.0
	if !r5.converged || de_abs(r5.value - exact_lp) > 1.0e-10 do return 0xDEAD0005
	digest = fnv1a64_f64(digest, r5.value)

	// Parametric singular quadrature sweeps
	for k := 1; k <= 16; k += 1 {
		p := 0.5 * f64(k)
		ro := tanh_sinh_integrate(f_sing_osc, p, 0.0, 1.0, 1.0e-10, 7)
		if !ro.converged do return 0xDEAD0010 | u64(k)
		digest = fnv1a64_f64(digest, ro.value)
		digest = fnv1a64_u64(digest, u64(ro.evals))

		re := tanh_sinh_integrate(f_exp_sing, 0.2 * f64(k), 0.0, 1.0, 1.0e-10, 7)
		if !re.converged do return 0xDEAD0030 | u64(k)
		digest = fnv1a64_f64(digest, re.value)
	}

	return digest
}
