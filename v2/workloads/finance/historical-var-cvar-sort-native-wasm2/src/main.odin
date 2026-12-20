package main

g_sim: PortfolioSim
g_scratch: [WINDOW_MAX]f64
g_scratch_ref: [WINDOW_MAX]f64
g_wbuf: [WINDOW_MAX]WeightedPnl
g_comp: [NUM_ASSETS]f64

fnv1a64 :: #force_inline proc "contextless" (h_in, v: u64) -> u64 {
	h := h_in ~ v
	return h * 1099511628211
}

quantize_f64 :: #force_inline proc "contextless" (x: f64) -> u64 {
	q := i64(x * 100.0 + (x >= 0.0 ? 0.5 : -0.5))
	return u64(q)
}

abs_f64 :: #force_inline proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

verify_var_kat :: proc "contextless" () -> bool {
	// 1. Uniform losses -100 .. -1 (100 points):
	//    At 95% confidence, tail_mass = 0.05, pos = 5.0 -> 5 worst are {-100, -99, -98, -97, -96}
	//    VaR_95 = 96.0, CVaR_95 = (100+99+98+97+96)/5 = 98.0
	for i in 0 ..< 100 {
		g_scratch_ref[i] = f64(-100 + ((i * 37) % 100)) // scrambled permutation of -100..-1
	}
	// Wait: (i * 37) % 100 is a permutation since gcd(37, 100) == 1!
	qs := compute_var_cvar_quickselect(g_scratch_ref[:100], g_scratch[:100], 100, 0.95)
	sr := compute_var_cvar_sorted(g_scratch_ref[:100], g_scratch[:100], 100, 0.95)
	if abs_f64(qs.var_loss - 96.0) > 1e-9 || abs_f64(qs.cvar_loss - 98.0) > 1e-9 {
		return false
	}
	if abs_f64(qs.var_loss - sr.var_loss) > 1e-12 || abs_f64(qs.cvar_loss - sr.cvar_loss) > 1e-12 {
		return false
	}
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_var_kat() {
		return 0xDEAD0001
	}

	init_portfolio_sim(&g_sim, 0x202612180701)

	h: u64 = 14695981039346656037
	confs := [4]f64{ 0.90, 0.95, 0.99, 0.995 }
	win_sizes := [2]int{ 250, 500 }

	for w_idx in 0 ..< 2 {
		win := win_sizes[w_idx]
		for start := 0; start + win <= TOTAL_DAYS; start += 64 {
			pnl_win := g_sim.pnl_series[start : start + win]

			for c_idx in 0 ..< 4 {
				conf := confs[c_idx]
				qs := compute_var_cvar_quickselect(pnl_win, g_scratch[:win], win, conf)
				sr := compute_var_cvar_sorted(pnl_win, g_scratch_ref[:win], win, conf)

				// Strict agreement between O(N) Quickselect and O(N log N) Quicksort
				if abs_f64(qs.var_loss - sr.var_loss) > 1e-6 || abs_f64(qs.cvar_loss - sr.cvar_loss) > 1e-6 {
					return 0xDEAD0002
				}
				// Coherent risk measure invariant: CVaR >= VaR
				if qs.cvar_loss + 1e-6 < qs.var_loss {
					return 0xDEAD0003
				}

				h = fnv1a64(h, quantize_f64(qs.var_loss))
				h = fnv1a64(h, quantize_f64(qs.cvar_loss))
			}

			// Age-weighted BRW 95% & 99% VaR/CVaR
			brw95 := compute_brw_var_cvar(pnl_win, g_wbuf[:win], win, 0.97, 0.95)
			brw99 := compute_brw_var_cvar(pnl_win, g_wbuf[:win], win, 0.97, 0.99)
			h = fnv1a64(h, quantize_f64(brw95.var_loss))
			h = fnv1a64(h, quantize_f64(brw95.cvar_loss))
			h = fnv1a64(h, quantize_f64(brw99.var_loss))
			h = fnv1a64(h, quantize_f64(brw99.cvar_loss))

			// Component CVaR attribution at 95%
			compute_component_cvar(&g_sim, start, win, g_wbuf[:win], 0.95, g_comp[:])
			for a in 0 ..< NUM_ASSETS {
				h = fnv1a64(h, quantize_f64(g_comp[a]))
			}
		}
	}

	return h
}
