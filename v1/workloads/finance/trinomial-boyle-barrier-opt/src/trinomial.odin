package main

MAX_STEPS :: 600
MAX_NODES :: 2 * MAX_STEPS + 1

// Static ping-pong node arrays for zero-allocation backward induction.
tree_curr: [MAX_NODES]f64
tree_next: [MAX_NODES]f64
spot_grid: [MAX_NODES]f64

// Select Boyle/Kamrad-Ritchken stretch parameter lambda aligned to the primary barrier
// while keeping risk-neutral branch probabilities strictly non-negative.
compute_aligned_lambda :: proc "contextless" (
	s0: f64,
	h_adj: f64,
	bkind: BarrierKind,
	sig_sqrt_dt: f64,
) -> f64 {
	default_lambda := 1.7320508075688772 // sqrt(3)
	if bkind == .Vanilla || bkind == .DoubleOut || h_adj <= 0.0 || sig_sqrt_dt <= 1e-12 {
		return default_lambda
	}
	dist := m_abs(m_ln(h_adj / s0))
	if dist <= 1e-9 {
		return default_lambda
	}
	raw_k := dist / (default_lambda * sig_sqrt_dt)
	k := m_round_i32(raw_k)
	if k < 1 {
		k = 1
	}
	cand := dist / (f64(k) * sig_sqrt_dt)
	if cand >= 1.25 && cand <= 2.45 {
		return cand
	}
	return default_lambda
}

apply_bg_correction :: proc "contextless" (h: f64, vol: f64, monitor_freq: i32, is_upper: bool) -> f64 {
	if monitor_freq <= 0 || h <= 0.0 {
		return h
	}
	dt_mon := 1.0 / f64(monitor_freq)
	shift := BG_BETA * vol * m_sqrt(dt_mon)
	if is_upper {
		return h * m_exp(shift)
	}
	return h * m_exp(-shift)
}

payoff_at :: proc "contextless" (s: f64, strike: f64, kind: OptionKind) -> f64 {
	if kind == .Call {
		return m_max(s - strike, 0.0)
	}
	return m_max(strike - s, 0.0)
}

is_knocked_out :: proc "contextless" (s: f64, h_up: f64, h_dn: f64, bkind: BarrierKind) -> bool {
	switch bkind {
	case .UpOut, .UpIn:
		return s >= h_up - 1e-12
	case .DownOut, .DownIn:
		return s <= h_dn + 1e-12
	case .DoubleOut:
		return (s >= h_up - 1e-12) || (s <= h_dn + 1e-12)
	case .Vanilla:
		return false
	}
	return false
}

// Price Knock-Out or Vanilla contract on Boyle trinomial lattice, returning price and layer 1/2 values for Greeks.
price_knockout_lattice :: proc "contextless" (
	c: BarrierContract,
	bkind: BarrierKind,
	h_up: f64,
	h_dn: f64,
	lambda: f64,
) -> (price: f64, v1u: f64, v1m: f64, v1d: f64, v2uu: f64, v2mm: f64, v2dd: f64, pu: f64, pm: f64, pd: f64, dx: f64) {
	n := int(c.steps)
	if n > MAX_STEPS do n = MAX_STEPS
	if n < 4 do n = 4

	dt := c.maturity / f64(n)
	sig2 := c.vol * c.vol
	nu := c.rate - c.div_yield - 0.5 * sig2
	dx = lambda * c.vol * m_sqrt(dt)
	df := m_exp(-c.rate * dt)

	// Boyle / Kamrad-Ritchken risk-neutral probabilities matching 1st and 2nd log-moments
	a := (sig2 * dt + nu * nu * dt * dt) / (dx * dx)
	b := (nu * dt) / dx
	pu = 0.5 * (a + b)
	pd = 0.5 * (a - b)
	pm = 1.0 - a
	// Clamp minor floating drift if any
	if pu < 0.0 do pu = 0.0
	if pd < 0.0 do pd = 0.0
	if pm < 0.0 do pm = 0.0
	psum := pu + pm + pd
	if psum > 0.0 {
		inv := 1.0 / psum
		pu *= inv
		pm *= inv
		pd *= inv
	}

	// Precompute log-spot levels at all nodes j in [-n, +n] stored at index j + n
	total := 2 * n + 1
	for idx := 0; idx < total; idx += 1 {
		j := idx - n
		spot_grid[idx] = c.spot * m_exp(f64(j) * dx)
	}

	// Terminal payoff at step n with barrier clamping
	for idx := 0; idx < total; idx += 1 {
		s := spot_grid[idx]
		if bkind != .Vanilla && is_knocked_out(s, h_up, h_dn, bkind) {
			tree_next[idx] = c.rebate
		} else {
			tree_next[idx] = payoff_at(s, c.strike, c.opt_kind)
		}
	}

	// Backward induction from step n-1 down to 0
	for step := n - 1; step >= 0; step -= 1 {
		lo := n - step
		hi := n + step
		for idx := lo; idx <= hi; idx += 1 {
			s := spot_grid[idx]
			if bkind != .Vanilla && is_knocked_out(s, h_up, h_dn, bkind) {
				tree_curr[idx] = c.rebate
			} else {
				val := df * (pu * tree_next[idx+1] + pm * tree_next[idx] + pd * tree_next[idx-1])
				tree_curr[idx] = val
			}
		}

		if step == 2 {
			v2uu = tree_curr[n+2]
			v2mm = tree_curr[n]
			v2dd = tree_curr[n-2]
		} else if step == 1 {
			v1u = tree_curr[n+1]
			v1m = tree_curr[n]
			v1d = tree_curr[n-1]
		}

		for idx := lo; idx <= hi; idx += 1 {
			tree_next[idx] = tree_curr[idx]
		}
	}

	price = tree_next[n]
	return
}

price_boyle_barrier :: proc "contextless" (c: BarrierContract) -> PriceResult {
	// Check immediate knock-out at t=0 against unadjusted barrier
	h_up_raw := c.barrier
	h_dn_raw := c.barrier_kind == .DoubleOut ? c.barrier_low : c.barrier

	h_up := apply_bg_correction(h_up_raw, c.vol, c.monitor_freq, true)
	h_dn := apply_bg_correction(h_dn_raw, c.vol, c.monitor_freq, false)

	dt := c.maturity / f64(c.steps)
	sig_sqrt_dt := c.vol * m_sqrt(dt)
	align_h := (c.barrier_kind == .UpOut || c.barrier_kind == .UpIn) ? h_up : h_dn
	lambda := compute_aligned_lambda(c.spot, align_h, c.barrier_kind, sig_sqrt_dt)

	// Always compute matched vanilla price on the exact same lambda lattice for In-Out parity & Greeks
	v_van, van1u, van1m, van1d, van2uu, van2mm, van2dd, pu, pm, pd, dx := price_knockout_lattice(
		c,
		.Vanilla,
		h_up,
		h_dn,
		lambda,
	)

	if c.barrier_kind == .Vanilla {
		s_u := c.spot * m_exp(dx)
		s_d := c.spot * m_exp(-dx)
		delta := (van1u - van1d) / (s_u - s_d)
		s_uu := c.spot * m_exp(2.0 * dx)
		s_dd := c.spot * m_exp(-2.0 * dx)
		d_up := (van2uu - van2mm) / (s_uu - c.spot)
		d_dn := (van2mm - van2dd) / (c.spot - s_dd)
		gamma := (d_up - d_dn) / (0.5 * (s_uu - s_dd))
		theta := (van1m - v_van) / dt
		return PriceResult{v_van, v_van, delta, gamma, theta, lambda, pu, pm, pd}
	}

	is_knock_in := c.barrier_kind == .UpIn || c.barrier_kind == .DownIn
	out_kind := c.barrier_kind
	if c.barrier_kind == .UpIn do out_kind = .UpOut
	if c.barrier_kind == .DownIn do out_kind = .DownOut

	v_out, o1u, o1m, o1d, o2uu, o2mm, o2dd, _, _, _, _ := price_knockout_lattice(
		c,
		out_kind,
		h_up,
		h_dn,
		lambda,
	)

	res := PriceResult{
		vanilla_price = v_van,
		lambda_used   = lambda,
		pu            = pu,
		pm            = pm,
		pd            = pd,
	}

	s_u := c.spot * m_exp(dx)
	s_d := c.spot * m_exp(-dx)
	s_uu := c.spot * m_exp(2.0 * dx)
	s_dd := c.spot * m_exp(-2.0 * dx)

	if is_knock_in {
		// In-Out parity with rebate discounted: V_in + V_out(with rebate) = V_vanilla + PV(rebate_if_not_hit)
		// Using zero-rebate parity when rebate == 0, or direct parity when rebate > 0:
		if c.rebate == 0.0 {
			res.price = v_van - v_out
			i1u := van1u - o1u
			i1m := van1m - o1m
			i1d := van1d - o1d
			i2uu := van2uu - o2uu
			i2mm := van2mm - o2mm
			i2dd := van2dd - o2dd
			res.delta = (i1u - i1d) / (s_u - s_d)
			d_up := (i2uu - i2mm) / (s_uu - c.spot)
			d_dn := (i2mm - i2dd) / (c.spot - s_dd)
			res.gamma = (d_up - d_dn) / (0.5 * (s_uu - s_dd))
			res.theta = (i1m - res.price) / dt
		} else {
			c_no_reb := c
			c_no_reb.rebate = 0.0
			v_out_nr, o1u_nr, o1m_nr, o1d_nr, o2uu_nr, o2mm_nr, o2dd_nr, _, _, _, _ := price_knockout_lattice(
				c_no_reb,
				out_kind,
				h_up,
				h_dn,
				lambda,
			)
			res.price = v_van - v_out_nr
			i1u := van1u - o1u_nr
			i1m := van1m - o1m_nr
			i1d := van1d - o1d_nr
			i2uu := van2uu - o2uu_nr
			i2mm := van2mm - o2mm_nr
			i2dd := van2dd - o2dd_nr
			res.delta = (i1u - i1d) / (s_u - s_d)
			d_up := (i2uu - i2mm) / (s_uu - c.spot)
			d_dn := (i2mm - i2dd) / (c.spot - s_dd)
			res.gamma = (d_up - d_dn) / (0.5 * (s_uu - s_dd))
			res.theta = (i1m - res.price) / dt
		}
	} else {
		res.price = v_out
		res.delta = (o1u - o1d) / (s_u - s_d)
		d_up := (o2uu - o2mm) / (s_uu - c.spot)
		d_dn := (o2mm - o2dd) / (c.spot - s_dd)
		res.gamma = (d_up - d_dn) / (0.5 * (s_uu - s_dd))
		res.theta = (o1m - res.price) / dt
	}

	return res
}
