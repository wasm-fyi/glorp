package main

g_samples: [MAX_SAMPLES]f64

fnv1a64_u64 :: proc "contextless" (h_in: u64, v_in: u64) -> u64 {
	x := h_in
	w := v_in
	for i := 0; i < 8; i += 1 {
		x ~= w & 0xFF
		x *= 1099511628211
		w >>= 8
	}
	return x
}

quant64 :: proc "contextless" (v: f64, scale: f64) -> u64 {
	return u64(round_i64(v * scale))
}

@(export)
benchmark :: proc "c" () -> u64 {
	Regime :: struct {
		mu:    f64,
		sigma: f64,
		xi:    f64,
		n:     int,
		seed:  u64,
	}

	regimes := [4]Regime{
		{24.0, 4.5, 0.0, 256, 0x243F6A8885A308D3},   // Gumbel
		{100.0, 18.0, 0.28, 256, 0x13198A2E03707344}, // Frechet heavy tail
		{42.0, 7.5, -0.22, 256, 0xA4093822299F31D0},  // Weibull bounded tail
		{65.0, 11.2, 0.14, 192, 0x082EFA98EC4E6C89},  // Mild heavy tail
	}

	h: u64 = 14695981039346656037
	for idx := 0; idx < 4; idx += 1 {
		reg := regimes[idx]
		buf := g_samples[:reg.n]
		generate_gev_sample(buf, reg.n, reg.mu, reg.sigma, reg.xi, reg.seed)
		sort_samples(buf, reg.n)
		fit := fit_gev_mle(buf, reg.n)

		if fit.nll_final > fit.nll_init + 1e-6 || fit.ks_stat > 0.15 {
			return 0xDEAD0000 | u64(idx)
		}

		h = fnv1a64_u64(h, u64(fit.iters))
		h = fnv1a64_u64(h, quant64(fit.mu_init, 1e6))
		h = fnv1a64_u64(h, quant64(fit.sigma_init, 1e6))
		h = fnv1a64_u64(h, quant64(fit.xi_init, 1e6))
		h = fnv1a64_u64(h, quant64(fit.mu, 1e6))
		h = fnv1a64_u64(h, quant64(fit.sigma, 1e6))
		h = fnv1a64_u64(h, quant64(fit.xi, 1e6))
		h = fnv1a64_u64(h, quant64(fit.nll_final, 1e6))
		h = fnv1a64_u64(h, quant64(fit.rl100, 1e5))
		h = fnv1a64_u64(h, quant64(fit.rl500, 1e5))
		h = fnv1a64_u64(h, quant64(fit.ks_stat, 1e7))
	}
	return h
}
