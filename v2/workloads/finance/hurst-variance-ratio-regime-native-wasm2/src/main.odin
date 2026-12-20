package main

g_series: [SERIES_LEN]f64

fnv1a64 :: #force_inline proc "contextless" (h_in, v: u64) -> u64 {
	h := h_in ~ v
	return h * 1099511628211
}

quantize_f64 :: #force_inline proc "contextless" (x: f64) -> u64 {
	q := i64(x * 1_000_000.0 + (x >= 0.0 ? 0.5 : -0.5))
	return u64(q)
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

rand_unit :: proc "contextless" (state: ^u64) -> f64 {
	return f64(splitmix64(state) >> 11) * (1.0 / 9007199254740992.0)
}

approx_normal :: proc "contextless" (state: ^u64) -> f64 {
	s := 0.0
	for _ in 0 ..< 6 {
		s += rand_unit(state)
	}
	return (s - 3.0) * 1.4142135623730951
}

// Generates AR(1) / regime-switching return series: r_t = mu + phi * (r_{t-1} - mu) + sigma_t * eps_t
generate_ar1_series :: proc "contextless" (out: []f64, n: int, phi, sigma, garch_mix: f64, seed: u64) {
	rng := seed
	prev := 0.0
	vol := sigma
	for i in 0 ..< n {
		eps := approx_normal(&rng)
		if garch_mix > 0.0 {
			vol = sqrt_f64((1.0 - garch_mix) * sigma * sigma + garch_mix * prev * prev)
		}
		r := phi * prev + vol * eps
		out[i] = r
		prev = r
	}
}

verify_regime_kat :: proc "contextless" () -> u64 {
	// 1. Strongly mean-reverting AR(1) with phi = -0.60
	generate_ar1_series(g_series[:], SERIES_LEN, -0.60, 0.01, 0.0, 0x1111222233334444)
	mr := classify_regime(g_series[:], SERIES_LEN)
	if mr.hurst >= 0.45 { return 0xDEAD1001 }
	if mr.vr[1] >= 0.65 { return 0xDEAD1002 }
	if mr.regime != .MEAN_REVERTING { return 0xDEAD1003 }

	// 2. Pure random walk (phi = 0.0)
	generate_ar1_series(g_series[:], SERIES_LEN, 0.0, 0.01, 0.0, 0x5555666677778888)
	rw := classify_regime(g_series[:], SERIES_LEN)
	if rw.hurst < 0.42 || rw.hurst > 0.65 { return 0xDEAD1004 }
	if rw.vr[1] < 0.80 || rw.vr[1] > 1.25 { return 0xDEAD1005 }
	if rw.regime != .RANDOM_WALK { return 0xDEAD1006 }

	// 3. Strongly persistent / trending AR(1) with phi = +0.72
	generate_ar1_series(g_series[:], SERIES_LEN, 0.72, 0.01, 0.0, 0x9999AAAABBBBCCCC)
	tr := classify_regime(g_series[:], SERIES_LEN)
	if tr.hurst <= 0.58 { return 0xDEAD1007 }
	if tr.vr[1] <= 1.80 { return 0xDEAD1008 }
	if tr.regime != .TRENDING { return 0xDEAD1009 }
	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	kat_err := verify_regime_kat()
	if kat_err != 0 {
		return kat_err
	}

	h: u64 = 14695981039346656037
	phis := [12]f64{ -0.65, -0.45, -0.25, -0.05, 0.00, 0.05, 0.25, 0.45, 0.62, -0.55, 0.52, 0.12 }
	garch := [12]f64{ 0.00, 0.15, 0.25, 0.30, 0.20, 0.35, 0.25, 0.15, 0.05, 0.20, 0.25, 0.40 }

	for s_idx in 0 ..< 12 {
		sigma := 0.0075 + 0.0015 * f64(s_idx % 4)
		seed := 0x202612180800 + u64(s_idx) * 7919
		generate_ar1_series(g_series[:], SERIES_LEN, phis[s_idx], sigma, garch[s_idx], seed)

		// Full 1024-day series regime estimation
		rep := classify_regime(g_series[:], SERIES_LEN)
		h = fnv1a64(h, u64(rep.regime))
		h = fnv1a64(h, quantize_f64(rep.hurst))
		h = fnv1a64(h, quantize_f64(rep.hurst_r2))
		h = fnv1a64(h, quantize_f64(rep.ann_vol))
		for k in 0 ..< NUM_VR_LAGS {
			h = fnv1a64(h, quantize_f64(rep.vr[k]))
			h = fnv1a64(h, quantize_f64(rep.z_homo[k]))
			h = fnv1a64(h, quantize_f64(rep.z_hetero[k]))
		}

		// Sub-window 512-day regime stability check
		sub := classify_regime(g_series[512:], 512)
		h = fnv1a64(h, u64(sub.regime))
		h = fnv1a64(h, quantize_f64(sub.hurst))
		h = fnv1a64(h, quantize_f64(sub.vr[1]))
	}

	return h
}
