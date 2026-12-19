package main

import "base:intrinsics"

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692

abs_d :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

sqrt_d :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	return intrinsics.sqrt(x)
}

wrap_pi :: proc "contextless" (x: f64) -> f64 {
	k := f64(i64(x / TWO_PI))
	r := x - k * TWO_PI
	if r > PI do r -= TWO_PI
	if r < -PI do r += TWO_PI
	return r
}

sin_d :: proc "contextless" (x_in: f64) -> f64 {
	x := wrap_pi(x_in)
	if x > PI * 0.5 {
		x = PI - x
	} else if x < -PI * 0.5 {
		x = -PI - x
	}
	x2 := x * x
	// Degree-13 minimax/Taylor on [-pi/2, pi/2]
	return x * (1.0 - x2 * (1.0/6.0 - x2 * (1.0/120.0 - x2 * (1.0/5040.0 - x2 * (1.0/362880.0 - x2 * (1.0/39916800.0 - x2 / 6227020800.0))))))
}

cos_d :: proc "contextless" (x_in: f64) -> f64 {
	return sin_d(x_in + PI * 0.5)
}

// Solves Kepler's equation M = E - e * sin(E) via Newton-Raphson
solve_kepler_E :: proc "contextless" (mean_anomaly: f64, ecc: f64) -> f64 {
	M := wrap_pi(mean_anomaly)
	E := M + ecc * sin_d(M)
	for _ in 0 ..< 8 {
		f := E - ecc * sin_d(E) - M
		fp := 1.0 - ecc * cos_d(E)
		d := f / fp
		E -= d
		if abs_d(d) < 1e-14 do break
	}
	return E
}
