package main

import "core:simd"

F32x4 :: simd.f32x4
I32x4 :: simd.i32x4

INV_SQRT_2PI :: 0.3989422804014327

// 4-lane SIMD exp(x) using IEEE-754 range reduction and 6th-order minimax polynomial
exp_f32x4 :: #force_inline proc "contextless" (x_in: F32x4) -> F32x4 {
	lo := F32x4(-87.0)
	hi := F32x4(88.0)
	x := simd.clamp(x_in, lo, hi)

	log2e := F32x4(1.4426950408889634)
	half := F32x4(0.5)
	zero := F32x4(0.0)
	ln2_hi := F32x4(0.693145751953125)
	ln2_lo := F32x4(1.428606765330187e-6)

	fx := x * log2e
	adj := simd.select(simd.lanes_ge(fx, zero), fx + half, fx - half)
	ki := cast(I32x4)adj
	kf := F32x4{f32(simd.extract(ki, 0)), f32(simd.extract(ki, 1)), f32(simd.extract(ki, 2)), f32(simd.extract(ki, 3))}

	r := (x - kf * ln2_hi) - kf * ln2_lo

	// Horner evaluation of exp(r) on [-ln(2)/2, ln(2)/2]
	p := F32x4(1.0 / 720.0)
	p = p * r + F32x4(1.0 / 120.0)
	p = p * r + F32x4(1.0 / 24.0)
	p = p * r + F32x4(1.0 / 6.0)
	p = p * r + F32x4(0.5)
	p = p * r + F32x4(1.0)
	p = p * r + F32x4(1.0)

	// Reconstruct 2^k via IEEE-754 exponent field ((k + 127) << 23)
	exp_bits := simd.shl(ki + I32x4(127), 23)
	scale := transmute(F32x4)exp_bits
	return p * scale
}

// 4-lane SIMD standard normal PDF phi(x) = exp(-0.5 * x^2) / sqrt(2*pi)
norm_pdf_f32x4 :: #force_inline proc "contextless" (x: F32x4) -> F32x4 {
	return F32x4(INV_SQRT_2PI) * exp_f32x4(F32x4(-0.5) * x * x)
}

// 4-lane SIMD standard normal CDF Phi(x) via Abramowitz & Stegun 26.2.17
norm_cdf_f32x4 :: proc "contextless" (x: F32x4) -> F32x4 {
	zero := F32x4(0.0)
	one := F32x4(1.0)
	is_neg := simd.lanes_lt(x, zero)
	ax := simd.select(is_neg, -x, x)

	t := one / (one + F32x4(0.2316419) * ax)
	poly := F32x4(1.330274429)
	poly = poly * t + F32x4(-1.821255978)
	poly = poly * t + F32x4(1.781477937)
	poly = poly * t + F32x4(-0.356563782)
	poly = poly * t + F32x4(0.319381530)
	poly = poly * t

	phi := norm_pdf_f32x4(ax)
	upper := one - phi * poly
	return simd.select(is_neg, one - upper, upper)
}

abs_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	return x < 0 ? -x : x
}
