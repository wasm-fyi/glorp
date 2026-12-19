package main

import "base:intrinsics"

PI_F64  :: 3.14159265358979323846
TAU_F64 :: 6.28318530717958647692
HALF_PI :: 1.57079632679489661923

F32x4 :: #simd[4]f32
I32x4 :: #simd[4]i32

// Deterministic pure-Wasm f64 sin/cos using range reduction + degree-11 minimax polynomial.
sin_f64 :: proc "contextless" (x_in: f64) -> f64 {
	x := x_in
	// Reduce to [-PI, PI]
	k := f64(i64(x * (1.0 / TAU_F64)))
	x -= k * TAU_F64
	if x > PI_F64 { x -= TAU_F64 }
	if x < -PI_F64 { x += TAU_F64 }

	// Map to [-PI/2, PI/2]
	if x > HALF_PI {
		x = PI_F64 - x
	} else if x < -HALF_PI {
		x = -PI_F64 - x
	}

	x2 := x * x
	// Taylor / minimax series on [-pi/2, pi/2]
	r := 1.0
	r = 1.0 - x2 * r / 110.0
	r = 1.0 - x2 * r / 72.0
	r = 1.0 - x2 * r / 42.0
	r = 1.0 - x2 * r / 20.0
	r = 1.0 - x2 * r / 6.0
	return x * r
}

cos_f64 :: proc "contextless" (x_in: f64) -> f64 {
	return sin_f64(x_in + HALF_PI)
}

sqrt_f32 :: proc "contextless" (x: f32) -> f32 {
	return intrinsics.sqrt(x)
}

abs_f32 :: proc "contextless" (x: f32) -> f32 {
	return x < 0.0 ? -x : x
}

load_f32x4 :: proc "contextless" (p: [^]f32) -> F32x4 #no_bounds_check {
	return F32x4{p[0], p[1], p[2], p[3]}
}

store_f32x4 :: proc "contextless" (p: [^]f32, v: F32x4) #no_bounds_check {
	arr := transmute([4]f32)v
	p[0] = arr[0]
	p[1] = arr[1]
	p[2] = arr[2]
	p[3] = arr[3]
}

// Saturating float-to-int conversion across 4 lanes (emits i32x4.trunc_sat_f32x4_s)
sat_f32x4_to_i32x4 :: proc "contextless" (v: F32x4, scale: f32, limit: f32) -> I32x4 {
	s := F32x4{scale, scale, scale, scale}
	hi := F32x4{limit, limit, limit, limit}
	lo := F32x4{-limit, -limit, -limit, -limit}
	scaled := v * s
	clamped := intrinsics.simd_clamp(scaled, lo, hi)
	// Round to nearest via +0.5/-0.5 before trunc_sat
	half := F32x4{0.5, 0.5, 0.5, 0.5}
	zero := F32x4{0.0, 0.0, 0.0, 0.0}
	neg_half := F32x4{-0.5, -0.5, -0.5, -0.5}
	is_neg := intrinsics.simd_lanes_lt(clamped, zero)
	bias := intrinsics.simd_select(is_neg, neg_half, half)
	return cast(I32x4)(clamped + bias)
}
