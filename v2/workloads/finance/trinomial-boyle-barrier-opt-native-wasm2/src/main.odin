package main

fnv1a64_u64 :: proc "contextless" (h_in, v: u64) -> u64 {
	h := h_in
	for s := u32(0); s < 64; s += 8 {
		h ~= (v >> s) & 0xff
		h *= 1099511628211
	}
	return h
}

quantize_f64 :: proc "contextless" (x, scale: f64) -> u64 {
	v := x * scale
	if v > 1e15 do v = 1e15
	if v < -1e15 do v = -1e15
	rounded := v >= 0.0 ? v + 0.5 : v - 0.5
	return u64(i64(rounded))
}

verify_invariants :: proc "contextless" () -> bool {
	// 1. Vanilla trinomial price vs analytical Black-Scholes
	c_van := BarrierContract{
		spot         = 100.0,
		strike       = 102.0,
		barrier      = 130.0,
		rebate       = 0.0,
		rate         = 0.045,
		div_yield    = 0.015,
		vol          = 0.24,
		maturity     = 1.0,
		steps        = 240,
		monitor_freq = 0,
		opt_kind     = .Call,
		barrier_kind = .Vanilla,
	}
	res_van := price_boyle_barrier(c_van)
	bs := bs_vanilla_price(c_van)
	if m_abs(res_van.price - bs) > 0.04 {
		return false
	}

	// 2. Up-and-Out + Up-and-In == Vanilla parity
	c_uo := c_van
	c_uo.barrier_kind = .UpOut
	c_ui := c_van
	c_ui.barrier_kind = .UpIn
	res_uo := price_boyle_barrier(c_uo)
	res_ui := price_boyle_barrier(c_ui)
	if m_abs((res_uo.price + res_ui.price) - res_uo.vanilla_price) > 1e-8 {
		return false
	}

	// 3. Broadie-Glasserman discrete monitoring increases Knock-Out price relative to continuous
	c_uo_disc := c_uo
	c_uo_disc.monitor_freq = 52
	res_uo_disc := price_boyle_barrier(c_uo_disc)
	if res_uo_disc.price <= res_uo.price {
		return false
	}

	return true
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	if !verify_invariants() {
		return 0xDEAD000200000001
	}

	// 24-contract institutional barrier option book covering Up/Down, In/Out, Double-Out,
	// discrete daily/weekly/monthly Broadie-Glasserman monitoring, and rebates.
	book := [24]BarrierContract{
		{100.0, 100.0, 125.0, 0.0, 0.0, 0.05, 0.01, 0.22, 1.0, 240, 0, .Call, .UpOut},
		{100.0, 100.0, 125.0, 0.0, 0.0, 0.05, 0.01, 0.22, 1.0, 240, 252, .Call, .UpOut},
		{100.0, 100.0, 125.0, 0.0, 0.0, 0.05, 0.01, 0.22, 1.0, 240, 52, .Call, .UpOut},
		{100.0, 100.0, 125.0, 0.0, 1.5, 0.05, 0.01, 0.22, 1.0, 240, 12, .Call, .UpOut},
		{100.0, 105.0, 130.0, 0.0, 0.0, 0.04, 0.02, 0.28, 0.75, 220, 252, .Call, .UpIn},
		{100.0, 95.0, 80.0, 0.0, 0.0, 0.045, 0.0, 0.25, 1.0, 260, 0, .Put, .DownIn},
		{100.0, 95.0, 80.0, 0.0, 0.0, 0.045, 0.0, 0.25, 1.0, 260, 252, .Put, .DownIn},
		{100.0, 95.0, 80.0, 0.0, 0.0, 0.045, 0.0, 0.25, 1.0, 260, 52, .Put, .DownIn},
		{100.0, 100.0, 82.0, 0.0, 2.0, 0.03, 0.01, 0.30, 1.5, 300, 252, .Put, .DownOut},
		{100.0, 102.0, 85.0, 0.0, 0.0, 0.05, 0.02, 0.20, 0.5, 180, 0, .Call, .DownOut},
		{100.0, 98.0, 118.0, 0.0, 0.0, 0.035, 0.015, 0.19, 1.0, 240, 52, .Put, .UpOut},
		{100.0, 98.0, 118.0, 0.0, 0.0, 0.035, 0.015, 0.19, 1.0, 240, 0, .Put, .UpIn},
		{110.0, 105.0, 135.0, 85.0, 0.0, 0.04, 0.01, 0.26, 1.0, 280, 252, .Call, .DoubleOut},
		{110.0, 105.0, 135.0, 85.0, 1.0, 0.04, 0.01, 0.26, 1.0, 280, 52, .Put, .DoubleOut},
		{50.0, 52.0, 65.0, 0.0, 0.0, 0.06, 0.025, 0.35, 2.0, 360, 252, .Call, .UpOut},
		{50.0, 48.0, 38.0, 0.0, 0.0, 0.06, 0.025, 0.35, 2.0, 360, 252, .Call, .DownIn},
		{1.10, 1.08, 1.20, 0.0, 0.0, 0.03, 0.02, 0.11, 0.5, 200, 252, .Call, .UpOut},
		{1.10, 1.12, 1.02, 0.0, 0.0, 0.03, 0.02, 0.11, 0.5, 200, 52, .Put, .DownIn},
		{250.0, 240.0, 310.0, 0.0, 5.0, 0.042, 0.008, 0.32, 1.25, 320, 252, .Call, .UpOut},
		{250.0, 260.0, 200.0, 0.0, 0.0, 0.042, 0.008, 0.32, 1.25, 320, 12, .Put, .DownOut},
		{100.0, 100.0, 112.0, 0.0, 0.0, 0.02, 0.0, 0.18, 0.25, 160, 252, .Call, .UpOut},
		{100.0, 100.0, 88.0, 0.0, 0.0, 0.02, 0.0, 0.18, 0.25, 160, 252, .Put, .DownIn},
		{100.0, 110.0, 140.0, 75.0, 0.0, 0.05, 0.03, 0.27, 1.5, 340, 0, .Call, .DoubleOut},
		{100.0, 90.0, 130.0, 0.0, 0.0, 0.05, 0.01, 0.24, 1.0, 400, 252, .Call, .UpIn},
	}

	checksum := u64(14695981039346656037)
	for i := 0; i < len(book); i += 1 {
		res := price_boyle_barrier(book[i])
		checksum = fnv1a64_u64(checksum, quantize_f64(res.price, 1000000.0))
		checksum = fnv1a64_u64(checksum, quantize_f64(res.delta, 1000000.0))
		checksum = fnv1a64_u64(checksum, quantize_f64(res.gamma, 1000000.0))
		checksum = fnv1a64_u64(checksum, quantize_f64(res.theta, 100000.0))
		checksum = fnv1a64_u64(checksum, quantize_f64(res.lambda_used, 100000.0))
	}

	return checksum
}
