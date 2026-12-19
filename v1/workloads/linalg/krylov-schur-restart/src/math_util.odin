package main

import "core:math"

PI_F64      :: 3.14159265358979323846
HALF_PI_F64 :: 1.57079632679489661923

abs_f64 :: #force_inline proc "contextless" (x: f64) -> f64 {
	return x < 0 ? -x : x
}

sqrt_f64 :: #force_inline proc "contextless" (x: f64) -> f64 {
	return x <= 0.0 ? 0.0 : math.sqrt(x)
}

hypot_f64 :: proc "contextless" (a, b: f64) -> f64 {
	x := abs_f64(a)
	y := abs_f64(b)
	if x == 0.0 { return y }
	if y == 0.0 { return x }
	if x > y {
		t := y / x
		return x * sqrt_f64(1.0 + t * t)
	}
	t := x / y
	return y * sqrt_f64(1.0 + t * t)
}

poly_sin :: proc "contextless" (x: f64) -> f64 {
	x2 := x * x
	return x * (1.0 + x2 * (-1.0/6.0 + x2 * (1.0/120.0 + x2 * (-1.0/5040.0 +
		x2 * (1.0/362880.0 + x2 * (-1.0/39916800.0 + x2 * (1.0/6227020800.0 - x2/1307674368000.0)))))))
}

poly_cos :: proc "contextless" (x: f64) -> f64 {
	x2 := x * x
	return 1.0 + x2 * (-0.5 + x2 * (1.0/24.0 + x2 * (-1.0/720.0 +
		x2 * (1.0/40320.0 + x2 * (-1.0/3628800.0 + x2 * (1.0/479001600.0 - x2/87178291200.0))))))
}

sincos_f64 :: proc "contextless" (theta: f64) -> (f64, f64) {
	two_pi := 2.0 * PI_F64
	k := i64(theta / two_pi)
	r := theta - f64(k) * two_pi
	if r > PI_F64 { r -= two_pi }
	if r < -PI_F64 { r += two_pi }

	qf := r / HALF_PI_F64
	q := i64(qf >= 0.0 ? qf + 0.5 : qf - 0.5)
	u := r - f64(q) * HALF_PI_F64
	su := poly_sin(u)
	cu := poly_cos(u)
	qm := ((q % 4) + 4) % 4
	switch qm {
	case 0: return su, cu
	case 1: return cu, -su
	case 2: return -su, -cu
	case:   return -cu, su
	}
}

sin_f64 :: proc "contextless" (theta: f64) -> f64 {
	s, _ := sincos_f64(theta)
	return s
}

cos_f64 :: proc "contextless" (theta: f64) -> f64 {
	_, c := sincos_f64(theta)
	return c
}
