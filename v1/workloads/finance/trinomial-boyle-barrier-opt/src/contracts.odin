package main

OptionKind :: enum {
	Call,
	Put,
}

BarrierKind :: enum {
	Vanilla,
	UpOut,
	DownOut,
	UpIn,
	DownIn,
	DoubleOut,
}

BarrierContract :: struct {
	spot:         f64,
	strike:       f64,
	barrier:      f64,
	barrier_low:  f64,
	rebate:       f64,
	rate:         f64,
	div_yield:    f64,
	vol:          f64,
	maturity:     f64,
	steps:        i32,
	monitor_freq: i32, // 0 = continuous, >0 = discrete checks per year (e.g. 252 daily, 52 weekly)
	opt_kind:     OptionKind,
	barrier_kind: BarrierKind,
}

PriceResult :: struct {
	price:         f64,
	vanilla_price: f64,
	delta:         f64,
	gamma:         f64,
	theta:         f64,
	lambda_used:   f64,
	pu:            f64,
	pm:            f64,
	pd:            f64,
}

bs_vanilla_price :: proc "contextless" (c: BarrierContract) -> f64 {
	if c.maturity <= 0.0 {
		if c.opt_kind == .Call {
			return m_max(c.spot - c.strike, 0.0)
		}
		return m_max(c.strike - c.spot, 0.0)
	}
	vol_sqrt_t := c.vol * m_sqrt(c.maturity)
	d1 := (m_ln(c.spot / c.strike) + (c.rate - c.div_yield + 0.5 * c.vol * c.vol) * c.maturity) / vol_sqrt_t
	d2 := d1 - vol_sqrt_t
	df_r := m_exp(-c.rate * c.maturity)
	df_q := m_exp(-c.div_yield * c.maturity)
	if c.opt_kind == .Call {
		return c.spot * df_q * m_norm_cdf(d1) - c.strike * df_r * m_norm_cdf(d2)
	}
	return c.strike * df_r * m_norm_cdf(-d2) - c.spot * df_q * m_norm_cdf(-d1)
}
