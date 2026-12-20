package main

import "core:simd"

MAX_SAMPLES :: 256

GEVFit :: struct {
	mu_init:    f64,
	sigma_init: f64,
	xi_init:    f64,
	mu:         f64,
	sigma:      f64,
	xi:         f64,
	nll_init:   f64,
	nll_final:  f64,
	iters:      i32,
	rl100:      f64,
	rl500:      f64,
	ks_stat:    f64,
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

generate_gev_sample :: proc "contextless" (
	dst: []f64, n: int, mu, sigma, xi: f64, seed: u64,
) {
	rng := seed
	for i := 0; i < n; i += 1 {
		r := splitmix64(&rng)
		// Open interval (0, 1) uniform
		u := (f64(r >> 11) + 0.5) / 9007199254740992.0
		t := -ln_f64(u) // standard exponential
		if abs_f64(xi) < 1e-8 {
			dst[i] = mu - sigma * ln_f64(t)
		} else {
			dst[i] = mu - (sigma / xi) * (1.0 - pow_pos(t, -xi))
		}
	}
}

sort_samples :: proc "contextless" (a: []f64, n: int) {
	// Heapsort (O(n log n) guaranteed, zero recursion)
	for start := (n - 2) / 2; start >= 0; start -= 1 {
		sift_down(a, start, n - 1)
	}
	for end := n - 1; end > 0; end -= 1 {
		a[0], a[end] = a[end], a[0]
		sift_down(a, 0, end - 1)
	}
}

sift_down :: proc "contextless" (a: []f64, start, end: int) {
	root := start
	for root * 2 + 1 <= end {
		child := root * 2 + 1
		swap := root
		if a[swap] < a[child] {
			swap = child
		}
		if child + 1 <= end && a[swap] < a[child + 1] {
			swap = child + 1
		}
		if swap == root {
			return
		}
		a[root], a[swap] = a[swap], a[root]
		root = swap
	}
}

// Hosking, Wallis & Wood (1985) L-moments estimator for GEV
fit_lmoments :: proc "contextless" (sorted: []f64, n: int) -> (mu, sigma, xi: f64) {
	b0 := 0.0
	b1 := 0.0
	b2 := 0.0
	fn := f64(n)
	fn1 := f64(n - 1)
	fn2 := f64(n - 2)

	for i := 0; i < n; i += 1 {
		fi := f64(i)
		x := sorted[i]
		b0 += x
		b1 += (fi / fn1) * x
		if i >= 1 {
			b2 += ((fi * (fi - 1.0)) / (fn1 * fn2)) * x
		}
	}
	b0 /= fn
	b1 /= fn
	b2 /= fn

	l1 := b0
	l2 := 2.0 * b1 - b0
	l3 := 6.0 * b2 - 6.0 * b1 + b0
	t3 := l3 / l2

	// Hosking shape parameter k = -xi
	c := 2.0 / (3.0 + t3) - LN2 / LN3
	k := 7.8590 * c + 2.9554 * c * c
	if abs_f64(k) < 1e-6 {
		xi = 0.0
		sigma = l2 / LN2
		mu = l1 - EULER * sigma
	} else {
		xi = -k
		g1k := gamma_pos(1.0 + k)
		sigma = (l2 * k) / ((1.0 - pow_pos(2.0, -k)) * g1k)
		mu = l1 - sigma * (1.0 - g1k) / k
	}
	return mu, max_f64(sigma, 1e-4), xi
}

// Evaluate negative log-likelihood and gradient wrt theta = (mu, log_sigma, xi)
// using SIMD128 f64x2 standardization & accumulation.
gev_nll_grad :: proc "contextless" (
	data: []f64, n: int, theta: [3]f64,
) -> (nll: f64, grad: [3]f64, valid: bool) {
	mu := theta[0]
	log_sig := theta[1]
	xi := theta[2]
	if log_sig < -12.0 || log_sig > 12.0 || xi < -0.49 || xi > 1.5 {
		return 1e30, {0, 0, 0}, false
	}
	sig := exp_f64(log_sig)
	inv_sig := 1.0 / sig

	sum_nll := 0.0
	g_mu := 0.0
	g_ls := 0.0
	g_xi := 0.0

	if abs_f64(xi) < 1e-5 {
		// Smooth Gumbel regime + Taylor gradient in xi
		v_mu := F64x2{mu, mu}
		v_inv_sig := F64x2{inv_sig, inv_sig}
		v_acc_z := F64x2{0.0, 0.0}

		i := 0
		for ; i + 1 < n; i += 2 {
			vx := F64x2{data[i], data[i + 1]}
			vz := (vx - v_mu) * v_inv_sig
			v_acc_z += vz
			z0 := simd.extract(vz, 0)
			z1 := simd.extract(vz, 1)
			e0 := exp_f64(-z0)
			e1 := exp_f64(-z1)
			sum_nll += log_sig + z0 + e0
			sum_nll += log_sig + z1 + e1

			g_mu += (-1.0 + e0) * inv_sig + (-1.0 + e1) * inv_sig
			g_ls += (1.0 - z0 + z0 * e0) + (1.0 - z1 + z1 * e1)
			g_xi += 0.5 * z0 * z0 * (e0 - 1.0) + z0 + 0.5 * z1 * z1 * (e1 - 1.0) + z1
		}
		if i < n {
			z := (data[i] - mu) * inv_sig
			e := exp_f64(-z)
			sum_nll += log_sig + z + e
			g_mu += (-1.0 + e) * inv_sig
			g_ls += 1.0 - z + z * e
			g_xi += 0.5 * z * z * (e - 1.0) + z
		}
		_ = simd_vec2_reduce_sum(v_acc_z)
	} else {
		inv_xi := 1.0 / xi
		v_mu := F64x2{mu, mu}
		v_inv_sig := F64x2{inv_sig, inv_sig}
		v_one := F64x2{1.0, 1.0}
		v_xi := F64x2{xi, xi}

		i := 0
		for ; i + 1 < n; i += 2 {
			vx := F64x2{data[i], data[i + 1]}
			vz := (vx - v_mu) * v_inv_sig
			vt := v_one + v_xi * vz
			t0 := simd.extract(vt, 0)
			t1 := simd.extract(vt, 1)
			if t0 <= 1e-10 || t1 <= 1e-10 {
				return 1e30, {0, 0, 0}, false
			}
			z0 := simd.extract(vz, 0)
			z1 := simd.extract(vz, 1)

			lt0 := ln_f64(t0)
			lt1 := ln_f64(t1)
			u0 := exp_f64(-inv_xi * lt0) // t0^(-1/xi)
			u1 := exp_f64(-inv_xi * lt1)

			sum_nll += log_sig + (1.0 + inv_xi) * lt0 + u0
			sum_nll += log_sig + (1.0 + inv_xi) * lt1 + u1

			// Analytic derivatives wrt mu, log_sigma, xi
			dt0_dmu := -xi * inv_sig
			dt1_dmu := -xi * inv_sig
			g_mu += ((1.0 + inv_xi) / t0 - inv_xi * u0 / t0) * dt0_dmu
			g_mu += ((1.0 + inv_xi) / t1 - inv_xi * u1 / t1) * dt1_dmu

			g_ls += 1.0 - ((1.0 + inv_xi) * xi * z0) / t0 + (u0 * z0) / t0
			g_ls += 1.0 - ((1.0 + inv_xi) * xi * z1) / t1 + (u1 * z1) / t1

			g_xi += -inv_xi * inv_xi * lt0 + (1.0 + inv_xi) * (z0 / t0) +
				u0 * (inv_xi * inv_xi * lt0 - inv_xi * (z0 / t0))
			g_xi += -inv_xi * inv_xi * lt1 + (1.0 + inv_xi) * (z1 / t1) +
				u1 * (inv_xi * inv_xi * lt1 - inv_xi * (z1 / t1))
		}
		if i < n {
			z := (data[i] - mu) * inv_sig
			t := 1.0 + xi * z
			if t <= 1e-10 {
				return 1e30, {0, 0, 0}, false
			}
			lt := ln_f64(t)
			u := exp_f64(-inv_xi * lt)
			sum_nll += log_sig + (1.0 + inv_xi) * lt + u
			g_mu += ((1.0 + inv_xi) / t - inv_xi * u / t) * (-xi * inv_sig)
			g_ls += 1.0 - ((1.0 + inv_xi) * xi * z) / t + (u * z) / t
			g_xi += -inv_xi * inv_xi * lt + (1.0 + inv_xi) * (z / t) +
				u * (inv_xi * inv_xi * lt - inv_xi * (z / t))
		}
	}

	return sum_nll, {g_mu, g_ls, g_xi}, true
}

gev_cdf :: proc "contextless" (x, mu, sig, xi: f64) -> f64 {
	z := (x - mu) / sig
	if abs_f64(xi) < 1e-6 {
		return exp_f64(-exp_f64(-z))
	}
	t := 1.0 + xi * z
	if t <= 0.0 {
		return xi > 0.0 ? 0.0 : 1.0
	}
	return exp_f64(-pow_pos(t, -1.0 / xi))
}

gev_quantile :: proc "contextless" (p, mu, sig, xi: f64) -> f64 {
	yp := -ln_f64(p)
	if abs_f64(xi) < 1e-6 {
		return mu - sig * ln_f64(yp)
	}
	return mu - (sig / xi) * (1.0 - pow_pos(yp, -xi))
}

fit_gev_mle :: proc "contextless" (sorted: []f64, n: int) -> GEVFit {
	mu0, sig0, xi0 := fit_lmoments(sorted, n)

	// Clamp initial shape so all samples strictly lie in support 1 + xi*(x-mu)/sigma > 0
	if xi0 > 0.0 {
		min_z := (sorted[0] - mu0) / sig0
		if 1.0 + xi0 * min_z <= 0.05 {
			xi0 = 0.0
		}
	} else if xi0 < 0.0 {
		max_z := (sorted[n - 1] - mu0) / sig0
		if 1.0 + xi0 * max_z <= 0.05 {
			xi0 = 0.0
		}
	}

	theta := [3]f64{mu0, ln_f64(sig0), xi0}
	f_cur, g_cur, ok := gev_nll_grad(sorted, n, theta)
	if !ok {
		theta = {mu0, ln_f64(sig0), 0.0}
		f_cur, g_cur, _ = gev_nll_grad(sorted, n, theta)
	}
	nll_init := f_cur

	// 3x3 BFGS inverse Hessian initialized to damped identity
	H := [3][3]f64{
		{0.1, 0.0, 0.0},
		{0.0, 0.05, 0.0},
		{0.0, 0.0, 0.02},
	}

	iters: i32 = 0
	for it := 0; it < 40; it += 1 {
		iters = i32(it + 1)
		gnorm := sqrt_f64(g_cur[0] * g_cur[0] + g_cur[1] * g_cur[1] + g_cur[2] * g_cur[2])
		if gnorm < 1e-6 {
			break
		}

		// Search direction d = -H * g
		d: [3]f64
		for i := 0; i < 3; i += 1 {
			d[i] = -(H[i][0] * g_cur[0] + H[i][1] * g_cur[1] + H[i][2] * g_cur[2])
		}
		slope := g_cur[0] * d[0] + g_cur[1] * d[1] + g_cur[2] * d[2]
		if slope >= 0.0 {
			d = {-g_cur[0] * 0.01, -g_cur[1] * 0.01, -g_cur[2] * 0.005}
			slope = g_cur[0] * d[0] + g_cur[1] * d[1] + g_cur[2] * d[2]
		}

		// Backtracking line search with Armijo & support feasibility check
		alpha := 1.0
		accepted := false
		theta_next := theta
		f_next := f_cur
		g_next := g_cur
		for ls := 0; ls < 24; ls += 1 {
			cand := [3]f64{
				theta[0] + alpha * d[0],
				theta[1] + alpha * d[1],
				theta[2] + alpha * d[2],
			}
			fc, gc, vok := gev_nll_grad(sorted, n, cand)
			if vok && fc <= f_cur + 1e-4 * alpha * slope {
				theta_next = cand
				f_next = fc
				g_next = gc
				accepted = true
				break
			}
			alpha *= 0.5
		}
		if !accepted {
			break
		}

		s := [3]f64{theta_next[0] - theta[0], theta_next[1] - theta[1], theta_next[2] - theta[2]}
		y := [3]f64{g_next[0] - g_cur[0], g_next[1] - g_cur[1], g_next[2] - g_cur[2]}
		sy := s[0] * y[0] + s[1] * y[1] + s[2] * y[2]

		if sy > 1e-12 {
			rho := 1.0 / sy
			// Standard BFGS inverse Hessian update: H = (I - rho s y^T) H (I - rho y s^T) + rho s s^T
			Hy: [3]f64
			for i := 0; i < 3; i += 1 {
				Hy[i] = H[i][0] * y[0] + H[i][1] * y[1] + H[i][2] * y[2]
			}
			yHy := y[0] * Hy[0] + y[1] * Hy[1] + y[2] * Hy[2]
			coeff := rho * (1.0 + rho * yHy)
			H_new: [3][3]f64
			for i := 0; i < 3; i += 1 {
				for j := 0; j < 3; j += 1 {
					H_new[i][j] = H[i][j] - rho * (s[i] * Hy[j] + Hy[i] * s[j]) + coeff * s[i] * s[j]
				}
			}
			H = H_new
		}

		theta = theta_next
		f_cur = f_next
		g_cur = g_next
		if abs_f64(s[0]) + abs_f64(s[1]) + abs_f64(s[2]) < 1e-8 {
			break
		}
	}

	mu_hat := theta[0]
	sig_hat := exp_f64(theta[1])
	xi_hat := theta[2]

	// Kolmogorov-Smirnov goodness-of-fit statistic
	ks := 0.0
	for i := 0; i < n; i += 1 {
		f_emp_hi := f64(i + 1) / f64(n)
		f_emp_lo := f64(i) / f64(n)
		f_mod := gev_cdf(sorted[i], mu_hat, sig_hat, xi_hat)
		ks = max_f64(ks, max_f64(abs_f64(f_emp_hi - f_mod), abs_f64(f_mod - f_emp_lo)))
	}

	return GEVFit{
		mu_init    = mu0,
		sigma_init = sig0,
		xi_init    = xi0,
		mu         = mu_hat,
		sigma      = sig_hat,
		xi         = xi_hat,
		nll_init   = nll_init,
		nll_final  = f_cur,
		iters      = iters,
		rl100      = gev_quantile(0.99, mu_hat, sig_hat, xi_hat),
		rl500      = gev_quantile(0.998, mu_hat, sig_hat, xi_hat),
		ks_stat    = ks,
	}
}
