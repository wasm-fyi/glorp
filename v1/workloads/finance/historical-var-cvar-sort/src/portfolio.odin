package main

NUM_ASSETS :: 12
TOTAL_DAYS :: 1024

PortfolioSim :: struct {
	returns:    [TOTAL_DAYS][NUM_ASSETS]f64,
	weights:    [NUM_ASSETS]f64,
	pnl_series: [TOTAL_DAYS]f64,
	notional:   f64,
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

init_portfolio_sim :: proc "contextless" (sim: ^PortfolioSim, seed: u64) {
	sim.notional = 10_000_000.0 // $10M book
	raw_w := [NUM_ASSETS]f64{ 0.14, 0.12, 0.11, 0.10, 0.09, 0.09, 0.08, 0.08, 0.07, 0.05, 0.04, 0.03 }
	for a in 0 ..< NUM_ASSETS {
		sim.weights[a] = raw_w[a]
	}

	rng := seed
	for d in 0 ..< TOTAL_DAYS {
		// Common market factor + fat-tail regime burst every ~85 days
		is_stress := (d % 89) >= 84
		mkt_vol := is_stress ? 0.026 : 0.0095
		z_mkt := approx_normal(&rng)
		jump := is_stress ? -0.018 * rand_unit(&rng) : 0.0

		pnl := 0.0
		for a in 0 ..< NUM_ASSETS {
			beta := 0.65 + 0.08 * f64(a)
			idio_vol := 0.006 + 0.0012 * f64(a % 4)
			r := 0.00025 + beta * (mkt_vol * z_mkt + jump) + idio_vol * approx_normal(&rng)
			sim.returns[d][a] = r
			pnl += sim.weights[a] * sim.notional * r
		}
		sim.pnl_series[d] = pnl
	}
}

// Computes exact Component CVaR for each of the 12 assets over a window at confidence alpha
compute_component_cvar :: proc "contextless" (
	sim: ^PortfolioSim,
	start_day: int,
	win_len: int,
	wbuf: []WeightedPnl,
	confidence: f64,
	out_comp: []f64,
) {
	for i in 0 ..< win_len {
		wbuf[i] = WeightedPnl{
			pnl    = sim.pnl_series[start_day + i],
			weight = 1.0,
			day    = start_day + i,
		}
	}
	quicksort_weighted(wbuf, 0, win_len - 1)
	k_tail := int((1.0 - confidence) * f64(win_len))
	if k_tail < 1 { k_tail = 1 }

	for a in 0 ..< NUM_ASSETS {
		out_comp[a] = 0.0
	}
	inv_k := 1.0 / f64(k_tail)
	for i in 0 ..< k_tail {
		day := wbuf[i].day
		for a in 0 ..< NUM_ASSETS {
			out_comp[a] += -(sim.weights[a] * sim.notional * sim.returns[day][a]) * inv_k
		}
	}
}
