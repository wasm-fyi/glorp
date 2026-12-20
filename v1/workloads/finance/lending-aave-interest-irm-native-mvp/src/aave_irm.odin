package main

NUM_RESERVES :: 5

ReserveConfig :: struct {
	optimal_utilization_ray: u128,
	base_variable_rate_ray:  u128,
	variable_slope1_ray:     u128,
	variable_slope2_ray:     u128,
	reserve_factor_bps:      u16,
	ltv_bps:                 u16,
	liq_threshold_bps:       u16,
	liq_bonus_bps:           u16,
}

ReserveState :: struct {
	cfg:                   ReserveConfig,
	available_liquidity:   u128, // WAD
	total_variable_debt:   u128, // WAD
	accrued_to_treasury:   u128, // WAD
	liquidity_index:       u128, // RAY
	variable_borrow_index: u128, // RAY
	liquidity_rate_ray:    u128, // RAY
	variable_borrow_rate:  u128, // RAY
	price_wad:             u128, // USD price in WAD
}

RateQuote :: struct {
	utilization_ray:  u128,
	borrow_rate_ray:  u128,
	supply_rate_ray:  u128,
}

AccountHealth :: struct {
	total_collateral_usd: u128,
	total_debt_usd:       u128,
	health_factor_wad:    u128,
	avg_ltv_bps:          u32,
	avg_lt_bps:           u32,
	liquidatable:         bool,
	max_seize_usd:        u128,
}

// Kinked two-slope utilization interest rate curve (Aave v3 DefaultReserveInterestRateStrategy)
compute_interest_rates :: proc "contextless" (cfg: ReserveConfig, avail_liq, total_debt: u128) -> RateQuote {
	if total_debt == 0 {
		return RateQuote{
			utilization_ray = 0,
			borrow_rate_ray = cfg.base_variable_rate_ray,
			supply_rate_ray = 0,
		}
	}

	total_supply := avail_liq + total_debt
	u_ray := ray_div(total_debt, total_supply)
	if u_ray > RAY { u_ray = RAY }

	u_opt := cfg.optimal_utilization_ray
	var_rate := cfg.base_variable_rate_ray

	if u_ray <= u_opt {
		ratio := ray_div(u_ray, u_opt)
		var_rate += ray_mul(cfg.variable_slope1_ray, ratio)
	} else {
		excess := u_ray - u_opt
		max_excess := RAY - u_opt
		excess_ratio := ray_div(excess, max_excess)
		var_rate += cfg.variable_slope1_ray + ray_mul(cfg.variable_slope2_ray, excess_ratio)
	}

	// supplyRate = borrowRate * utilization * (1 - reserveFactor)
	one_minus_rf := BPS_BASE - u128(cfg.reserve_factor_bps)
	overall_rate := ray_mul(var_rate, u_ray)
	liq_rate := (overall_rate * one_minus_rf) / BPS_BASE

	return RateQuote{
		utilization_ray = u_ray,
		borrow_rate_ray = var_rate,
		supply_rate_ray = liq_rate,
	}
}

update_reserve :: proc "contextless" (r: ^ReserveState, dt_secs: u64) {
	if dt_secs > 0 && r.total_variable_debt > 0 {
		lin_int := calculate_linear_interest(r.liquidity_rate_ray, dt_secs)
		comp_int := calculate_compounded_interest(r.variable_borrow_rate, dt_secs)

		prev_debt := r.total_variable_debt
		r.liquidity_index = ray_mul(lin_int, r.liquidity_index)
		r.variable_borrow_index = ray_mul(comp_int, r.variable_borrow_index)

		new_debt := ray_mul(prev_debt, comp_int)
		debt_accrued := new_debt > prev_debt ? (new_debt - prev_debt) : 0
		r.total_variable_debt = new_debt
		r.accrued_to_treasury += (debt_accrued * u128(r.cfg.reserve_factor_bps)) / BPS_BASE
	}

	q := compute_interest_rates(r.cfg, r.available_liquidity, r.total_variable_debt)
	r.variable_borrow_rate = q.borrow_rate_ray
	r.liquidity_rate_ray = q.supply_rate_ray
}

evaluate_account_health :: proc "contextless" (
	reserves: ^[NUM_RESERVES]ReserveState,
	collateral_wad: ^[NUM_RESERVES]u128,
	debt_wad: ^[NUM_RESERVES]u128,
) -> AccountHealth {
	col_usd: u128 = 0
	debt_usd: u128 = 0
	weighted_ltv: u128 = 0
	weighted_lt: u128 = 0

	for i := 0; i < NUM_RESERVES; i += 1 {
		c := collateral_wad[i]
		if c > 0 {
			val := wad_mul(c, reserves[i].price_wad)
			col_usd += val
			weighted_ltv += val * u128(reserves[i].cfg.ltv_bps)
			weighted_lt += val * u128(reserves[i].cfg.liq_threshold_bps)
		}
		d := debt_wad[i]
		if d > 0 {
			debt_usd += wad_mul(d, reserves[i].price_wad)
		}
	}

	if debt_usd == 0 {
		return AccountHealth{
			total_collateral_usd = col_usd,
			total_debt_usd       = 0,
			health_factor_wad    = WAD * 1000,
			avg_ltv_bps          = col_usd > 0 ? u32(weighted_ltv / col_usd) : 0,
			avg_lt_bps           = col_usd > 0 ? u32(weighted_lt / col_usd) : 0,
			liquidatable         = false,
			max_seize_usd        = 0,
		}
	}

	avg_ltv := col_usd > 0 ? u32(weighted_ltv / col_usd) : 0
	avg_lt := col_usd > 0 ? u32(weighted_lt / col_usd) : 0
	col_times_lt := weighted_lt / BPS_BASE
	hf := wad_div(col_times_lt, debt_usd)

	liq := hf < WAD
	max_seize: u128 = 0
	if liq {
		// Aave v3 close factor: 50% if HF >= 0.95e18, 100% if HF < 0.95e18
		close_bps := u128(hf < ((WAD * 95) / 100) ? 10000 : 5000)
		debt_cover := (debt_usd * close_bps) / BPS_BASE
		// Apply liquidation bonus (using reserve 1 WETH bonus 10500 bps as reference)
		bonus_bps := u128(reserves[1].cfg.liq_bonus_bps)
		max_seize = (debt_cover * bonus_bps) / BPS_BASE
		if max_seize > col_usd { max_seize = col_usd }
	}

	return AccountHealth{
		total_collateral_usd = col_usd,
		total_debt_usd       = debt_usd,
		health_factor_wad    = hf,
		avg_ltv_bps          = avg_ltv,
		avg_lt_bps           = avg_lt,
		liquidatable         = liq,
		max_seize_usd        = max_seize,
	}
}
