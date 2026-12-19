package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 0x100000001b3
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 0xcbf29ce484222325

	// Three violent ultrasonic cavitation regimes (26.5 kHz in water)
	cases := [3]struct {
		r0:   f64,
		pa:   f64,
		freq: f64,
	}{
		{r0 = 4.5e-6, pa = 1.35 * 101325.0, freq = 26500.0},
		{r0 = 6.0e-6, pa = 1.48 * 101325.0, freq = 26500.0},
		{r0 = 8.5e-6, pa = 1.60 * 101325.0, freq = 22000.0},
	}

	for idx in 0..<3 {
		c := cases[idx]
		p := BubbleParams{
			r0    = c.r0,
			rho   = 998.2,
			sigma = 0.0728,
			mu    = 0.001,
			p0    = 101325.0,
			pv    = 2330.0,
			pa    = c.pa,
			freq  = c.freq,
			gamma = 1.4,
		}
		p.pg0 = p.p0 + (2.0 * p.sigma) / p.r0 - p.pv

		// Simulate 1.5 acoustic cycles (growth, violent collapse, rebound)
		t_end := 1.5 / p.freq
		summary: BubbleSummary
		summary, checksum = integrate_rayleigh_plesset(&p, t_end, checksum)

		// Verify physical cavitation collapse signatures:
		// Bubble expands past R0, violently collapses below 0.5*R0, and reaches >10x ambient pressure
		if summary.r_max <= p.r0 * 1.5 ||
		   summary.r_min >= p.r0 * 0.55 ||
		   summary.p_collapse <= p.p0 * 10.0 ||
		   summary.accepted_steps < 50 {
			return 0xDEAD000700000001 + u64(idx)
		}

		checksum = fnv1a64_u64(checksum, transmute(u64)summary.r_min)
		checksum = fnv1a64_u64(checksum, transmute(u64)summary.r_max)
		checksum = fnv1a64_u64(checksum, transmute(u64)summary.v_peak)
		checksum = fnv1a64_u64(checksum, transmute(u64)summary.p_collapse)
		checksum = fnv1a64_u64(checksum, summary.accepted_steps)
	}

	return checksum
}
