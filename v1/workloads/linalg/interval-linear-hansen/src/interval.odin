package main

import "core:math"

Interval :: struct {
	lo: f64,
	hi: f64,
}

abs_f64 :: #force_inline proc "contextless" (x: f64) -> f64 {
	return x < 0 ? -x : x
}

min2_f64 :: #force_inline proc "contextless" (a, b: f64) -> f64 {
	return a < b ? a : b
}

max2_f64 :: #force_inline proc "contextless" (a, b: f64) -> f64 {
	return a > b ? a : b
}

// IEEE-754 bit-exact predecessor (rounds toward -infinity by 1 ULP)
pred_f64 :: #force_inline proc "contextless" (x: f64) -> f64 {
	if math.is_nan(x) || x == math.NEG_INF_F64 {
		return x
	}
	if x == 0.0 {
		return -transmute(f64)u64(1)
	}
	bits := transmute(u64)x
	if x > 0.0 {
		bits -= 1
	} else {
		bits += 1
	}
	return transmute(f64)bits
}

// IEEE-754 bit-exact successor (rounds toward +infinity by 1 ULP)
succ_f64 :: #force_inline proc "contextless" (x: f64) -> f64 {
	if math.is_nan(x) || x == math.INF_F64 {
		return x
	}
	if x == 0.0 {
		return transmute(f64)u64(1)
	}
	bits := transmute(u64)x
	if x > 0.0 {
		bits += 1
	} else {
		bits -= 1
	}
	return transmute(f64)bits
}

iv_point :: #force_inline proc "contextless" (x: f64) -> Interval {
	return Interval{x, x}
}

iv_mid_rad :: #force_inline proc "contextless" (mid, rad: f64) -> Interval {
	r := abs_f64(rad)
	if r == 0.0 {
		return Interval{mid, mid}
	}
	return Interval{pred_f64(mid - r), succ_f64(mid + r)}
}

iv_add :: #force_inline proc "contextless" (a, b: Interval) -> Interval {
	return Interval{pred_f64(a.lo + b.lo), succ_f64(a.hi + b.hi)}
}

iv_sub :: #force_inline proc "contextless" (a, b: Interval) -> Interval {
	return Interval{pred_f64(a.lo - b.hi), succ_f64(a.hi - b.lo)}
}

iv_mul :: #force_inline proc "contextless" (a, b: Interval) -> Interval {
	p1 := a.lo * b.lo
	p2 := a.lo * b.hi
	p3 := a.hi * b.lo
	p4 := a.hi * b.hi
	lo := min2_f64(min2_f64(p1, p2), min2_f64(p3, p4))
	hi := max2_f64(max2_f64(p1, p2), max2_f64(p3, p4))
	return Interval{pred_f64(lo), succ_f64(hi)}
}

iv_scale :: #force_inline proc "contextless" (s: f64, a: Interval) -> Interval {
	if s >= 0.0 {
		return Interval{pred_f64(s * a.lo), succ_f64(s * a.hi)}
	}
	return Interval{pred_f64(s * a.hi), succ_f64(s * a.lo)}
}

iv_div :: proc "contextless" (a, b: Interval) -> (Interval, bool) {
	if b.lo <= 0.0 && b.hi >= 0.0 {
		return Interval{}, false
	}
	inv_lo := pred_f64(1.0 / b.hi)
	inv_hi := succ_f64(1.0 / b.lo)
	return iv_mul(a, Interval{inv_lo, inv_hi}), true
}

iv_mid :: #force_inline proc "contextless" (a: Interval) -> f64 {
	return 0.5 * (a.lo + a.hi)
}

iv_rad :: #force_inline proc "contextless" (a: Interval) -> f64 {
	return succ_f64(0.5 * (a.hi - a.lo))
}

iv_width :: #force_inline proc "contextless" (a: Interval) -> f64 {
	return a.hi - a.lo
}

iv_contains_pt :: #force_inline proc "contextless" (a: Interval, x: f64) -> bool {
	return x >= a.lo && x <= a.hi
}

iv_strict_subset :: #force_inline proc "contextless" (inner, outer: Interval) -> bool {
	return inner.lo > outer.lo && inner.hi < outer.hi
}

iv_intersect :: proc "contextless" (a, b: Interval) -> (Interval, bool) {
	lo := max2_f64(a.lo, b.lo)
	hi := min2_f64(a.hi, b.hi)
	if lo > hi {
		return Interval{}, false
	}
	return Interval{lo, hi}, true
}

// Pure freestanding range-reduced sin/cos (zero host imports)
PI_F64      :: 3.14159265358979323846
HALF_PI_F64 :: 1.57079632679489661923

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

// Rump's epsilon-inflation: [mid - (1 + eps)*rad - tiny, mid + (1 + eps)*rad + tiny]
iv_eps_inflate :: proc "contextless" (a: Interval, eps: f64) -> Interval {
	m := 0.5 * (a.lo + a.hi)
	r := 0.5 * (a.hi - a.lo)
	tiny := 1e-14 * (1.0 + abs_f64(m))
	nr := (1.0 + eps) * r + tiny
	return Interval{pred_f64(m - nr), succ_f64(m + nr)}
}
