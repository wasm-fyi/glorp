package main

import "core:simd"

fnv64 :: proc "contextless" (h, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

init_default_reserves :: proc "contextless" (r: ^[NUM_RESERVES]ReserveState) {
	// 0: USDC (Uopt=90%, base=0%, slope1=6%, slope2=60%, RF=10%, LTV=77%, LT=80%, Bonus=105%)
	r[0] = ReserveState{
		cfg = ReserveConfig{
			optimal_utilization_ray = (RAY * 90) / 100,
			base_variable_rate_ray  = 0,
			variable_slope1_ray     = (RAY * 6) / 100,
			variable_slope2_ray     = (RAY * 60) / 100,
			reserve_factor_bps      = 1000,
			ltv_bps                 = 7700,
			liq_threshold_bps       = 8000,
			liq_bonus_bps           = 10450,
		},
		available_liquidity   = 80_000_000 * WAD,
		total_variable_debt   = 320_000_000 * WAD,
		liquidity_index       = RAY,
		variable_borrow_index = RAY,
		price_wad             = 1 * WAD,
	}
	// 1: WETH (Uopt=80%, base=0%, slope1=2.7%, slope2=80%, RF=15%, LTV=80.5%, LT=83%, Bonus=105%)
	r[1] = ReserveState{
		cfg = ReserveConfig{
			optimal_utilization_ray = (RAY * 80) / 100,
			base_variable_rate_ray  = 0,
			variable_slope1_ray     = (RAY * 27) / 1000,
			variable_slope2_ray     = (RAY * 80) / 100,
			reserve_factor_bps      = 1500,
			ltv_bps                 = 8050,
			liq_threshold_bps       = 8300,
			liq_bonus_bps           = 10500,
		},
		available_liquidity   = 450_000 * WAD,
		total_variable_debt   = 550_000 * WAD,
		liquidity_index       = RAY,
		variable_borrow_index = RAY,
		price_wad             = 3200 * WAD,
	}
	// 2: WBTC (Uopt=45%, base=0%, slope1=4%, slope2=300%, RF=20%, LTV=73%, LT=78%, Bonus=105%)
	r[2] = ReserveState{
		cfg = ReserveConfig{
			optimal_utilization_ray = (RAY * 45) / 100,
			base_variable_rate_ray  = 0,
			variable_slope1_ray     = (RAY * 4) / 100,
			variable_slope2_ray     = (RAY * 300) / 100,
			reserve_factor_bps      = 2000,
			ltv_bps                 = 7300,
			liq_threshold_bps       = 7800,
			liq_bonus_bps           = 10500,
		},
		available_liquidity   = 28_000 * WAD,
		total_variable_debt   = 12_000 * WAD,
		liquidity_index       = RAY,
		variable_borrow_index = RAY,
		price_wad             = 92_000 * WAD,
	}
	// 3: DAI (Uopt=80%, base=1%, slope1=5%, slope2=75%, RF=10%, LTV=75%, LT=78%, Bonus=105%)
	r[3] = ReserveState{
		cfg = ReserveConfig{
			optimal_utilization_ray = (RAY * 80) / 100,
			base_variable_rate_ray  = (RAY * 1) / 100,
			variable_slope1_ray     = (RAY * 5) / 100,
			variable_slope2_ray     = (RAY * 75) / 100,
			reserve_factor_bps      = 1000,
			ltv_bps                 = 7500,
			liq_threshold_bps       = 7800,
			liq_bonus_bps           = 10500,
		},
		available_liquidity   = 30_000_000 * WAD,
		total_variable_debt   = 90_000_000 * WAD,
		liquidity_index       = RAY,
		variable_borrow_index = RAY,
		price_wad             = 1 * WAD,
	}
	// 4: wstETH (Uopt=45%, base=0.5%, slope1=4.5%, slope2=80%, RF=15%, LTV=78%, LT=81%, Bonus=107%)
	r[4] = ReserveState{
		cfg = ReserveConfig{
			optimal_utilization_ray = (RAY * 45) / 100,
			base_variable_rate_ray  = (RAY * 5) / 1000,
			variable_slope1_ray     = (RAY * 45) / 1000,
			variable_slope2_ray     = (RAY * 80) / 100,
			reserve_factor_bps      = 1500,
			ltv_bps                 = 7800,
			liq_threshold_bps       = 8100,
			liq_bonus_bps           = 10700,
		},
		available_liquidity   = 520_000 * WAD,
		total_variable_debt   = 180_000 * WAD,
		liquidity_index       = RAY,
		variable_borrow_index = RAY,
		price_wad             = 3750 * WAD,
	}
	for i := 0; i < NUM_RESERVES; i += 1 {
		update_reserve(&r[i], 0)
	}
}

verify_kat :: proc "contextless" () -> bool {
	// 1. Exact WadRayMath identities
	if ray_mul(2 * RAY, 3 * RAY) != 6 * RAY { return false }
	if ray_div(3 * RAY, 2 * RAY) != (RAY * 15) / 10 { return false }
	if ray_to_wad(wad_to_ray(12345 * WAD)) != 12345 * WAD { return false }

	// 2. Kinked utilization rate endpoints (U=0, U=Uopt, U=100%)
	reserves: [NUM_RESERVES]ReserveState
	init_default_reserves(&reserves)
	cfg := reserves[0].cfg // USDC: Uopt=0.90, base=0, slope1=0.06, slope2=0.60

	q0 := compute_interest_rates(cfg, 100 * WAD, 0)
	if q0.borrow_rate_ray != 0 || q0.supply_rate_ray != 0 { return false }

	q_kink := compute_interest_rates(cfg, 10 * WAD, 90 * WAD) // U = 90% = Uopt
	if q_kink.borrow_rate_ray != cfg.variable_slope1_ray { return false }

	q_full := compute_interest_rates(cfg, 0, 100 * WAD) // U = 100%
	expected_full := cfg.variable_slope1_ray + cfg.variable_slope2_ray
	if q_full.borrow_rate_ray != expected_full { return false }

	// 3. Compounded 1-year interest at 10% APR -> ~1.10517 * RAY
	comp1y := calculate_compounded_interest((RAY * 10) / 100, u64(SECONDS_PER_YEAR))
	diff_comp := comp1y > (RAY * 110517) / 100000 ? (comp1y - (RAY * 110517) / 100000) : ((RAY * 110517) / 100000 - comp1y)
	if diff_comp > RAY / 100000 { return false }

	// 4. Borrower Health Factor & Liquidation threshold check
	col: [NUM_RESERVES]u128
	dbt: [NUM_RESERVES]u128
	col[1] = 10 * WAD       // 10 WETH * $3200 = $32,000 collateral (LT=83% -> $26,560)
	dbt[0] = 16_000 * WAD   // $16,000 USDC debt -> HF = 26560 / 16000 = 1.66
	h1 := evaluate_account_health(&reserves, &col, &dbt)
	if h1.liquidatable || h1.health_factor_wad != (WAD * 166) / 100 { return false }

	// Crash WETH price 45% -> $1760 -> col=$17,600 -> LT=$14,608 -> HF = 0.913 < 0.95 (100% close factor!)
	reserves[1].price_wad = 1760 * WAD
	h2 := evaluate_account_health(&reserves, &col, &dbt)
	if !h2.liquidatable || h2.health_factor_wad >= (WAD * 95) / 100 { return false }

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_kat() {
		return 0xDEAD0001
	}

	reserves: [NUM_RESERVES]ReserveState
	init_default_reserves(&reserves)

	h: u64 = 14695981039346656037
	rng: u64 = 0xAA7E_DEF1_2026_0001

	// Packed signed 16-bit market shock deltas; unpacking & sign-extending exercises Wasm2 sign-ext
	shock_packed: [8]u32 = {0xFFFFFE3E, 0x000000DC, 0xFFFFFCCC, 0x00000096, 0xFFFFFB50, 0x000002A8, 0xFFFFFECA, 0x00000190}

	// Simulate 160 market blocks (~1 month of utilization shifts, index compounding, and borrower health checks)
	for step := 0; step < 160; step += 1 {
		rng += 0x9e3779b97f4a7c15
		z := rng
		z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ~ (z >> 27)) * 0x94d049bb133111eb
		z = z ~ (z >> 31)

		// Apply signed price & utilization shocks across reserves
		for r := 0; r < NUM_RESERVES; r += 1 {
			idx := (step + r) & 7
			// Dynamic runtime bit-field sign extension + table shock (exercises Wasm2 sign-ext)
			dyn_delta := i64(i16(u16((z >> u64(r * 7)) & 0xFFFF))) >> 7
			sb := i64(i32(shock_packed[idx])) + dyn_delta
			if r == 1 || r == 2 || r == 4 {
				// Volatile collateral price move
				new_p := (i64(reserves[r].price_wad / WAD) * (10000 + sb / 4)) / 10000
				if new_p < 500 { new_p = 500 }
				reserves[r].price_wad = u128(new_p) * WAD
			}
			// Utilization shift: borrow or repay +/- 4% of available liquidity
			delta_sign := ((z >> u64(r * 5)) & 1) == 0 ? 1 : -1
			mag := reserves[r].available_liquidity / 32
			if delta_sign > 0 && reserves[r].available_liquidity > mag * 2 {
				reserves[r].available_liquidity -= mag
				reserves[r].total_variable_debt += mag
			} else if reserves[r].total_variable_debt > mag * 2 {
				reserves[r].total_variable_debt -= mag
				reserves[r].available_liquidity += mag
			}
			update_reserve(&reserves[r], 14_400) // 4-hour accrual step
		}

		// Evaluate 4 leveraged borrower positions per block
		for b := 0; b < 4; b += 1 {
			col: [NUM_RESERVES]u128
			dbt: [NUM_RESERVES]u128
			col[1] = u128(8 + b * 3) * WAD
			col[2] = u128(1 + (b & 1)) * (WAD / 2)
			col[4] = u128(4 + b * 2) * WAD
			dbt[0] = u128(45_000 + b * 18_000 + (step & 15) * 1_500) * WAD
			dbt[3] = u128(20_000 + b * 9_000) * WAD

			ah := evaluate_account_health(&reserves, &col, &dbt)
			h = fnv64(h, u64(ah.health_factor_wad / 1_000_000_000_000))
			h = fnv64(h, u64(ah.max_seize_usd / WAD))
			h = fnv64(h, u64(ah.avg_lt_bps))
		}
	}

	// Accumulate final reserve indices & accrued protocol fees via SIMD lanes
	idx_acc := simd.u64x2{0, 0}
	for r := 0; r < NUM_RESERVES; r += 1 {
		idx_vec := simd.u64x2{
			u64(reserves[r].liquidity_index / 1_000_000_000_000_000),
			u64(reserves[r].variable_borrow_index / 1_000_000_000_000_000),
		}
		idx_acc += idx_vec
		h = fnv64(h, u64(reserves[r].variable_borrow_rate / 1_000_000_000_000_000))
		h = fnv64(h, u64(reserves[r].accrued_to_treasury / WAD))
	}
	arr := simd.to_array(idx_acc)
	h = fnv64(h, arr[0])
	h = fnv64(h, arr[1])

	return h
}
