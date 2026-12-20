package main

import "core:simd"

PI :: f32(3.14159265358979323846)
TWO_PI :: f32(6.28318530717958647692)
HALF_PI :: f32(1.57079632679489661923)

F32x4 :: #simd[4]f32
I32x4 :: #simd[4]i32

Rng :: struct {
	state: u64,
}

rng_next_u64 :: proc "contextless" (r: ^Rng) -> u64 {
	r.state += 0x9e3779b97f4a7c15
	z := r.state
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

rng_f32 :: proc "contextless" (r: ^Rng) -> f32 {
	v := u32(rng_next_u64(r) >> 40)
	return f32(v) * (1.0 / 16777216.0)
}

rng_range :: proc "contextless" (r: ^Rng, lo, hi: f32) -> f32 {
	return lo + (hi - lo) * rng_f32(r)
}

abs_f32 :: proc "contextless" (x: f32) -> f32 {
	return x < 0.0 ? -x : x
}

min_f32 :: proc "contextless" (a, b: f32) -> f32 {
	return a < b ? a : b
}

max_f32 :: proc "contextless" (a, b: f32) -> f32 {
	return a > b ? a : b
}

clamp_f32 :: proc "contextless" (x, lo, hi: f32) -> f32 {
	return min_f32(max_f32(x, lo), hi)
}

wrap_angle :: proc "contextless" (a_in: f32) -> f32 {
	a := a_in
	for a > PI {
		a -= TWO_PI
	}
	for a < -PI {
		a += TWO_PI
	}
	return a
}

// Fast IEEE-friendly Newton-Raphson sqrt via SIMD128 f32x4.sqrt hardware op.
sqrt_f32 :: proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 {
		return 0.0
	}
	v := F32x4{x, 1.0, 1.0, 1.0}
	r := simd.sqrt(v)
	return simd.extract(r, 0)
}

cos_approx :: proc "contextless" (x_in: f32) -> f32 {
	x := wrap_angle(x_in)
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

sin_approx :: proc "contextless" (x_in: f32) -> f32 {
	return cos_approx(x_in - HALF_PI)
}

atan2_approx :: proc "contextless" (y, x: f32) -> f32 {
	if x == 0.0 && y == 0.0 {
		return 0.0
	}
	ax := abs_f32(x)
	ay := abs_f32(y)
	mn := min_f32(ax, ay)
	mx := max_f32(ax, ay)
	a := mn / mx
	s := a * a
	r := ((-0.0464964749 * s + 0.15931422) * s - 0.327622764) * s * a + a
	if ay > ax {
		r = HALF_PI - r
	}
	if x < 0.0 {
		r = PI - r
	}
	if y < 0.0 {
		r = -r
	}
	return r
}

// Compute 4 squared SE(2) distances at once using SIMD128 f32x4.
se2_dist_sq_batch4 :: proc "contextless" (
	qx, qy, qth: f32,
	nx, ny, nth: F32x4,
	ang_weight: f32,
) -> F32x4 {
	dx := F32x4{qx, qx, qx, qx} - nx
	dy := F32x4{qy, qy, qy, qy} - ny
	dth := F32x4{qth, qth, qth, qth} - nth
	// Approximate wrapped angle penalty via (1 - cos) ~ 0.5 * dth^2 clamped, or linear wrap
	w := F32x4{ang_weight, ang_weight, ang_weight, ang_weight}
	return dx * dx + dy * dy + w * (dth * dth)
}
