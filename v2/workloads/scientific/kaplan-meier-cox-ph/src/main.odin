package main

import "core:math"

g_subs: [MAX_OBS]Subject

mix64 :: proc "contextless" (x_in: u64) -> u64 {
	x := x_in + 0x9E3779B97F4A7C15
	x = (x ~ (x >> 30)) * 0xBF58476D1CE4E5B9
	x = (x ~ (x >> 27)) * 0x94D049BB133111EB
	return x ~ (x >> 31)
}

fnv1a64 :: proc "contextless" (h, v: u64) -> u64 {
	x := h
	w := v
	for _i := 0; _i < 8; _i += 1 {
		x = (x ~ (w & 0xFF)) * 1099511628211
		w >>= 8
	}
	return x
}

quantize_f64 :: proc "contextless" (x, scale: f64) -> u64 {
	s := x * scale
	r := i64(s + 0.5) if s >= 0.0 else i64(s - 0.5)
	return u64(r)
}

uniform01 :: proc "contextless" (rng: ^u64) -> f64 {
	rng^ = mix64(rng^)
	u := f64(rng^ >> 11) / 9007199254740992.0
	if u < 1.0e-12 {
		u = 1.0e-12
	}
	if u > 1.0 - 1.0e-12 {
		u = 1.0 - 1.0e-12
	}
	return u
}

generate_cohort :: proc "contextless" (
	subs: []Subject,
	p: int,
	true_beta: ^[MAX_COVS]f64,
	tie_grid: f64,
	censor_rate: f64,
	seed: u64,
) {
	rng := seed
	n := len(subs)
	lambda :: 0.045
	gamma :: 1.35

	for i := 0; i < n; i += 1 {
		arm: i32 = 1 if (i & 1) == 1 else 0
		subs[i].arm = arm
		subs[i].x[0] = 1.0 if arm == 1 else 0.0
		for k := 1; k < p; k += 1 {
			u1 := uniform01(&rng)
			u2 := uniform01(&rng)
			// Box-Muller N(0, 1) truncated to [-2.5, 2.5]
			z := math.sqrt(-2.0 * pure_ln(u1)) * pure_cos(6.283185307179586 * u2)
			if z > 2.5 {
				z = 2.5
			} else if z < -2.5 {
				z = -2.5
			}
			subs[i].x[k] = z
		}
		for k := p; k < MAX_COVS; k += 1 {
			subs[i].x[k] = 0.0
		}

		eta := dot_covs_simd(true_beta, &subs[i].x)
		u_t := uniform01(&rng)
		t_event := pure_pow(-pure_ln(u_t) / (lambda * pure_exp(eta)), 1.0 / gamma)

		u_c := uniform01(&rng)
		t_cens := -pure_ln(u_c) / censor_rate

		obs_t := t_event if t_event <= t_cens else t_cens
		ev: i32 = 1 if t_event <= t_cens else 0

		// Quantize follow-up visit time onto tie_grid to exercise Breslow ties
		if tie_grid > 0.0 {
			q := math.floor(obs_t / tie_grid + 0.5) * tie_grid
			if q < tie_grid {
				q = tie_grid
			}
			obs_t = q
		}
		subs[i].time = obs_t
		subs[i].event = ev
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037

	// Cohort 1: N=512 clinical trial with p=8 covariates and discrete follow-up ties
	beta_true_1 := [MAX_COVS]f64{-0.75, 0.55, -0.40, 0.30, 0.25, -0.20, 0.15, -0.10}
	generate_cohort(g_subs[:512], 8, &beta_true_1, 0.25, 0.035, 0x434F585F50485F31)
	sort_subjects_by_time(g_subs[:512])

	km1 := compute_km_and_logrank(g_subs[:512])
	cox1 := fit_cox_ph(g_subs[:512], 8)
	if !cox1.converged || cox1.lrt_chi2 < 20.0 || cox1.c_index < 0.65 {
		return 0xDEAD0001
	}

	h = fnv1a64(h, u64(km1.n_events))
	h = fnv1a64(h, quantize_f64(km1.s_final, 1.0e8))
	h = fnv1a64(h, quantize_f64(km1.se_final, 1.0e8))
	h = fnv1a64(h, quantize_f64(km1.rmst, 1.0e6))
	h = fnv1a64(h, quantize_f64(km1.na_cumhaz, 1.0e8))
	h = fnv1a64(h, quantize_f64(km1.logrank_chi2, 1.0e6))
	h = fnv1a64(h, quantize_f64(cox1.loglik_opt, 1.0e6))
	h = fnv1a64(h, quantize_f64(cox1.lrt_chi2, 1.0e6))
	h = fnv1a64(h, quantize_f64(cox1.c_index, 1.0e8))
	for k := 0; k < 8; k += 1 {
		h = fnv1a64(h, quantize_f64(cox1.beta[k], 1.0e7))
		h = fnv1a64(h, quantize_f64(cox1.se[k], 1.0e7))
	}

	// Cohort 2: N=384 reliability cohort with heavier ties & higher censoring
	beta_true_2 := [MAX_COVS]f64{-0.95, 0.42, 0.35, -0.50, 0.18, 0.22, -0.14, 0.08}
	generate_cohort(g_subs[:384], 8, &beta_true_2, 0.50, 0.06, 0x434F585F50485F32)
	sort_subjects_by_time(g_subs[:384])

	km2 := compute_km_and_logrank(g_subs[:384])
	cox2 := fit_cox_ph(g_subs[:384], 8)
	if !cox2.converged || cox2.lrt_chi2 < 15.0 || km2.logrank_chi2 <= 0.0 {
		return 0xDEAD0002
	}

	h = fnv1a64(h, u64(km2.n_events))
	h = fnv1a64(h, quantize_f64(km2.s_final, 1.0e8))
	h = fnv1a64(h, quantize_f64(km2.logrank_chi2, 1.0e6))
	h = fnv1a64(h, quantize_f64(cox2.loglik_opt, 1.0e6))
	h = fnv1a64(h, quantize_f64(cox2.c_index, 1.0e8))
	for k := 0; k < 8; k += 1 {
		h = fnv1a64(h, quantize_f64(cox2.beta[k], 1.0e7))
	}

	return h
}
