package main

import "core:simd"

Swaption_Batch4 :: struct {
	fwd_rate: F32x4,
	strike:   F32x4,
	sigma_n:  F32x4,
	expiry_t: F32x4,
	annuity:  F32x4,
	sign_cp:  F32x4, // +1.0 for Payer, -1.0 for Receiver
}

Swaption_Result4 :: struct {
	price: F32x4,
	delta: F32x4,
	gamma: F32x4,
	vega:  F32x4,
	theta: F32x4,
}

price_bachelier_4x :: proc "contextless" (b: Swaption_Batch4) -> Swaption_Result4 {
	sqrt_t := simd.sqrt(b.expiry_t)
	stddev := b.sigma_n * sqrt_t
	diff := b.fwd_rate - b.strike
	d := diff / stddev
	signed_d := b.sign_cp * d

	cdf_sd := norm_cdf_f32x4(signed_d)
	pdf_d := norm_pdf_f32x4(d)

	price := b.annuity * (b.sign_cp * diff * cdf_sd + stddev * pdf_d)
	delta := b.annuity * b.sign_cp * cdf_sd
	gamma := (b.annuity * pdf_d) / stddev
	vega := b.annuity * sqrt_t * pdf_d
	theta := F32x4(-0.5) * b.annuity * b.sigma_n * pdf_d / sqrt_t

	return Swaption_Result4{
		price = price,
		delta = delta,
		gamma = gamma,
		vega  = vega,
		theta = theta,
	}
}

// Computes present-value swap annuity A = sum_{k=1..M} dt * exp(-r(t_k) * t_k)
// supporting negative zero-rates using 4-lane SIMD exponentials.
compute_swap_annuity :: proc "contextless" (r_short: f32, r_slope: f32, start_t: f32, tenor_yrs: int, freq: int) -> f32 {
	dt := 1.0 / f32(freq)
	total_periods := tenor_yrs * freq
	acc: f32 = 0.0

	k := 1
	for k + 3 <= total_periods {
		t4 := F32x4{
			start_t + f32(k) * dt,
			start_t + f32(k + 1) * dt,
			start_t + f32(k + 2) * dt,
			start_t + f32(k + 3) * dt,
		}
		// Nelson-Siegel-like linear curve r(t) = r_short + r_slope * (1 - exp(-0.35*t))
		rate4 := F32x4(r_short) + F32x4(r_slope) * (F32x4(1.0) - exp_f32x4(F32x4(-0.35) * t4))
		df4 := exp_f32x4(-rate4 * t4)
		arr := simd.to_array(df4)
		acc += (arr[0] + arr[1] + arr[2] + arr[3]) * dt
		k += 4
	}
	for k <= total_periods {
		tk := start_t + f32(k) * dt
		t4 := F32x4{tk, tk, tk, tk}
		rate := r_short + r_slope * (1.0 - simd.extract(exp_f32x4(F32x4(-0.35) * t4), 0))
		df := simd.extract(exp_f32x4(F32x4(-rate * tk)), 0)
		acc += df * dt
		k += 1
	}
	return acc
}
