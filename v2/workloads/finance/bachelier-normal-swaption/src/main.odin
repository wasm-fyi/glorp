package main

import "core:simd"

fnv64 :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

quant_f32x4 :: proc "contextless" (h_in: u64, v: F32x4, scale: f32) -> u64 {
	scaled := v * F32x4(scale)
	// Truncating SIMD float->int conversion (exercises nontrapping-fptoint)
	qi := cast(I32x4)simd.clamp(scaled, F32x4(-2.0e9), F32x4(2.0e9))
	arr := simd.to_array(qi)
	h := h_in
	h = fnv64(h, u64(u32(arr[0])))
	h = fnv64(h, u64(u32(arr[1])))
	h = fnv64(h, u64(u32(arr[2])))
	h = fnv64(h, u64(u32(arr[3])))
	return h
}

verify_kat :: proc "contextless" () -> bool {
	// 1. Standard normal CDF symmetry & quantiles
	c := norm_cdf_f32x4(F32x4{0.0, -1.959964, 1.959964, -3.0})
	ca := simd.to_array(c)
	if abs_f32(ca[0] - 0.5) > 1e-6 { return false }
	if abs_f32(ca[1] - 0.025) > 1e-5 { return false }
	if abs_f32(ca[2] - 0.975) > 1e-5 { return false }
	if abs_f32(ca[3] - 0.0013499) > 2e-5 { return false }

	// 2. Negative-rate ATM swaption: F = K = -0.0050 (-50 bps), sigma_n = 60 bps, T = 2.0, A = 4.95
	atm := Swaption_Batch4{
		fwd_rate = F32x4{-0.0050, -0.0050, -0.0075, -0.0075},
		strike   = F32x4{-0.0050, -0.0050, -0.0025, -0.0025},
		sigma_n  = F32x4{0.0060, 0.0060, 0.0055, 0.0055},
		expiry_t = F32x4{2.0, 2.0, 3.0, 3.0},
		annuity  = F32x4{4.95, 4.95, 9.20, 9.20},
		sign_cp  = F32x4{1.0, -1.0, 1.0, -1.0},
	}
	res := price_bachelier_4x(atm)
	p := simd.to_array(res.price)
	g := simd.to_array(res.gamma)
	th := simd.to_array(res.theta)

	// ATM Payer == Receiver == 4.95 * 0.0060 * sqrt(2) * 0.39894228 = 0.0167562
	if abs_f32(p[0] - p[1]) > 1e-6 { return false }
	if abs_f32(p[0] - 0.0167562) > 5e-6 { return false }

	// Put-Call parity for negative rates: Payer - Receiver = A * (F - K) = 9.20 * (-0.0050) = -0.0460
	if abs_f32((p[2] - p[3]) - (-0.0460)) > 1e-5 { return false }

	// Bachelier PDE identity: Theta + 0.5 * sigma_n^2 * Gamma == 0
	s2 := f32(0.0055 * 0.0055)
	if abs_f32(th[2] + 0.5 * s2 * g[2]) > 1e-6 { return false }

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_kat() {
		return 0xDEAD0001
	}

	h: u64 = 14695981039346656037

	// 4 currency regimes: EUR (-0.55% short), CHF (-0.75% short), JPY (-0.15% short), USD (+4.25% short)
	r_shorts := [4]f32{-0.0055, -0.0075, -0.0015, 0.0425}
	r_slopes := [4]f32{0.0120, 0.0095, 0.0065, -0.0080}

	for batch := 0; batch < 128; batch += 1 {
		ccy := batch & 3
		expiry := 0.25 + f32((batch >> 2) % 10) * 0.75
		tenor := 2 + ((batch >> 3) % 15)
		ann := compute_swap_annuity(r_shorts[ccy], r_slopes[ccy], expiry, tenor, 2)

		base_fwd := r_shorts[ccy] + r_slopes[ccy] * 0.45 + f32((batch % 7) - 3) * 0.0012
		vol_base := 0.0038 + f32((batch % 5)) * 0.0009

		b := Swaption_Batch4{
			fwd_rate = F32x4{base_fwd, base_fwd, base_fwd - 0.0020, base_fwd + 0.0020},
			strike   = F32x4{base_fwd - 0.0040, base_fwd, base_fwd + 0.0040, base_fwd - 0.0015},
			sigma_n  = F32x4{vol_base, vol_base * 1.08, vol_base * 0.94, vol_base * 1.15},
			expiry_t = F32x4{expiry, expiry, expiry + 0.5, expiry + 1.0},
			annuity  = F32x4{ann, ann, ann * 0.97, ann * 0.94},
			sign_cp  = (batch & 4) == 0 ? F32x4{1.0, 1.0, -1.0, -1.0} : F32x4{-1.0, 1.0, 1.0, -1.0},
		}

		res := price_bachelier_4x(b)
		h = quant_f32x4(h, res.price, 1_000_000.0)
		h = quant_f32x4(h, res.delta, 100_000.0)
		h = quant_f32x4(h, res.gamma, 10_000.0)
		h = quant_f32x4(h, res.vega, 10_000.0)
		h = quant_f32x4(h, res.theta, 100_000.0)
	}

	return h
}
