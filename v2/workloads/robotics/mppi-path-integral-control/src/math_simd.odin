package main

import "core:simd"
import "base:intrinsics"

F32x4 :: #simd[4]f32
I32x4 :: #simd[4]i32
U32x4 :: #simd[4]u32

PI :: f32(3.14159265358979323846)
TWO_PI :: f32(6.28318530717958647692)
HALF_PI :: f32(1.57079632679489661923)

// 4-lane deterministic xorshift32 PRNG for parallel Gaussian noise generation
Rng4 :: struct {
	s: U32x4,
}

rng4_init :: proc "contextless" (seed: u32) -> Rng4 {
	return Rng4{
		s = U32x4{
			seed ~ 0x9e3779b9,
			seed ~ 0x85ebca6b,
			seed ~ 0xc2b2ae35,
			seed ~ 0x27d4eb2f,
		},
	}
}

rng4_next_u32 :: proc "contextless" (r: ^Rng4) -> U32x4 {
	x := r.s
	x ~= simd.shl(x, U32x4{13, 13, 13, 13})
	x ~= simd.shr(x, U32x4{17, 17, 17, 17})
	x ~= simd.shl(x, U32x4{5, 5, 5, 5})
	r.s = x
	return x
}

rng4_uniform01 :: proc "contextless" (r: ^Rng4) -> F32x4 {
	u := rng4_next_u32(r)
	// Map upper 24 bits to (0, 1] safely away from 0 for log()
	mant := simd.shr(u, U32x4{8, 8, 8, 8}) | U32x4{1, 1, 1, 1}
	arr := simd.to_array(mant)
	scale :: f32(1.0 / 16777216.0)
	return F32x4{
		f32(arr[0]) * scale,
		f32(arr[1]) * scale,
		f32(arr[2]) * scale,
		f32(arr[3]) * scale,
	}
}

sqrt_scalar :: proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 {
		return 0.0
	}
	return intrinsics.sqrt(x)
}

sqrt4 :: proc "contextless" (v: F32x4) -> F32x4 {
	a := simd.to_array(v)
	return F32x4{sqrt_scalar(a[0]), sqrt_scalar(a[1]), sqrt_scalar(a[2]), sqrt_scalar(a[3])}
}

wrap_angle_scalar :: proc "contextless" (a_in: f32) -> f32 {
	a := a_in
	for a > PI {
		a -= TWO_PI
	}
	for a < -PI {
		a += TWO_PI
	}
	return a
}

cos_scalar :: proc "contextless" (x_in: f32) -> f32 {
	x := wrap_angle_scalar(x_in)
	sign: f32 = 1.0
	if x > HALF_PI {
		x = PI - x
		sign = -1.0
	} else if x < -HALF_PI {
		x = -PI - x
		sign = -1.0
	}
	x2 := x * x
	c := 1.0 + x2 * (-0.5 + x2 * (0.041666667 + x2 * (-0.0013888889 + x2 * 0.000024801587)))
	return sign * c
}

sin_scalar :: proc "contextless" (x_in: f32) -> f32 {
	return cos_scalar(x_in - HALF_PI)
}

cos4 :: proc "contextless" (v: F32x4) -> F32x4 {
	a := simd.to_array(v)
	return F32x4{cos_scalar(a[0]), cos_scalar(a[1]), cos_scalar(a[2]), cos_scalar(a[3])}
}

sin4 :: proc "contextless" (v: F32x4) -> F32x4 {
	a := simd.to_array(v)
	return F32x4{sin_scalar(a[0]), sin_scalar(a[1]), sin_scalar(a[2]), sin_scalar(a[3])}
}

// Fast range-reduced exp(x) for softmax weights (clamped to [-30, 0])
exp_scalar :: proc "contextless" (x_in: f32) -> f32 {
	x := x_in
	if x < -30.0 {
		return 0.0
	}
	if x > 0.0 {
		x = 0.0
	}
	// exp(x) = 2^k * exp(r), k = round(x / ln2)
	INV_LN2 :: f32(1.4426950408889634)
	LN2 :: f32(0.6931471805599453)
	kf := x * INV_LN2
	k := i32(kf - 0.5) if kf < 0.0 else i32(kf + 0.5)
	r := x - f32(k) * LN2
	// 5th-order Taylor polynomial for exp(r) on [-ln2/2, ln2/2]
	p := 1.0 + r * (1.0 + r * (0.5 + r * (0.16666667 + r * (0.041666667 + r * 0.0083333338))))
	// Scale by 2^k via IEEE-754 exponent bits (k is in [-44, 0])
	exp_bits := u32(k + 127) << 23
	pow2k := transmute(f32)exp_bits
	return p * pow2k
}

exp4 :: proc "contextless" (v: F32x4) -> F32x4 {
	// Clamp on vector before scalar polynomial + bit-scale
	clamped := simd.clamp(v, F32x4{-30.0, -30.0, -30.0, -30.0}, F32x4{0.0, 0.0, 0.0, 0.0})
	a := simd.to_array(clamped)
	return F32x4{exp_scalar(a[0]), exp_scalar(a[1]), exp_scalar(a[2]), exp_scalar(a[3])}
}

// Fast natural log on (0, 1] for Box-Muller sampling
ln_scalar :: proc "contextless" (x_in: f32) -> f32 {
	x := x_in
	if x < 1e-7 {
		x = 1e-7
	}
	bits := transmute(u32)x
	exp_i := i32((bits >> 23) & 0xff) - 127
	mant_bits := (bits & 0x007fffff) | (127 << 23)
	m := transmute(f32)mant_bits
	if m > 1.41421356 {
		m *= 0.5
		exp_i += 1
	}
	y := (m - 1.0) / (m + 1.0)
	y2 := y * y
	ln_m := 2.0 * y * (1.0 + y2 * (0.33333333 + y2 * (0.2 + y2 * 0.14285714)))
	LN2 :: f32(0.6931471805599453)
	return f32(exp_i) * LN2 + ln_m
}

// Generate 4 standard normal variates using Box-Muller
rng4_normal :: proc "contextless" (r: ^Rng4) -> F32x4 {
	u1 := rng4_uniform01(r)
	u2 := rng4_uniform01(r)
	a1 := simd.to_array(u1)
	a2 := simd.to_array(u2)
	mag := F32x4{
		sqrt_scalar(-2.0 * ln_scalar(a1[0])),
		sqrt_scalar(-2.0 * ln_scalar(a1[1])),
		sqrt_scalar(-2.0 * ln_scalar(a1[2])),
		sqrt_scalar(-2.0 * ln_scalar(a1[3])),
	}
	c := cos4(u2 * F32x4{TWO_PI, TWO_PI, TWO_PI, TWO_PI})
	return mag * c
}
