package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692
LN2 :: 0.69314718055994530942
INV_LN2 :: 1.44269504088896340736

w_abs :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

w_max :: proc "contextless" (a, b: f64) -> f64 {
	return a > b ? a : b
}

w_min :: proc "contextless" (a, b: f64) -> f64 {
	return a < b ? a : b
}

w_clamp :: proc "contextless" (x, lo, hi: f64) -> f64 {
	if x < lo do return lo
	if x > hi do return hi
	return x
}

w_sqrt :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	bits := transmute(u64)x
	guess := transmute(f64)((bits >> 1) + 0x1ff8000000000000)
	y := guess
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	return y
}

w_exp :: proc "contextless" (x: f64) -> f64 {
	if x > 709.0 do return 1e308
	if x < -745.0 do return 0.0

	k_f := x * INV_LN2
	k := int(k_f >= 0.0 ? k_f + 0.5 : k_f - 0.5)
	r := x - f64(k) * LN2

	// Degree-9 Horner polynomial for exp(r), |r| <= ln(2)/2
	p := 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 + r * (1.0 / 120.0 + r * (1.0 / 720.0 + r * (1.0 / 5040.0 + r * (1.0 / 40320.0 + r / 362880.0))))))))

	if k >= -1022 && k <= 1023 {
		scale_bits := u64(k + 1023) << 52
		return p * (transmute(f64)scale_bits)
	}
	if k < -1022 {
		// Subnormal scaling
		res := p
		for i := 0; i < -k; i += 1 {
			res *= 0.5
		}
		return res
	}
	return p
}

w_pow_int :: proc "contextless" (base: f64, exp: int) -> f64 {
	res := 1.0
	b := base
	e := exp
	if e < 0 {
		b = 1.0 / b
		e = -e
	}
	for e > 0 {
		if (e & 1) != 0 {
			res *= b
		}
		b *= b
		e >>= 1
	}
	return res
}

w_pow_frac :: proc "contextless" (base: f64, exp: f64) -> f64 {
	if base <= 0.0 do return 0.0
	// Simple natural log via range reduction + atanh series, then exp
	bits := transmute(u64)base
	k := int((bits >> 52) & 0x7FF) - 1023
	mant := transmute(f64)((bits & 0x000FFFFFFFFFFFFF) | 0x3FF0000000000000)
	if mant > 1.4142135623730951 {
		mant *= 0.5
		k += 1
	}
	u := (mant - 1.0) / (mant + 1.0)
	u2 := u * u
	ln_m := 2.0 * u * (1.0 + u2 * (1.0 / 3.0 + u2 * (1.0 / 5.0 + u2 * (1.0 / 7.0 + u2 * (1.0 / 9.0 + u2 * (1.0 / 11.0))))))
	ln_x := ln_m + f64(k) * LN2
	return w_exp(exp * ln_x)
}

w_sin :: proc "contextless" (x: f64) -> f64 {
	// Range reduce to [-pi, pi]
	n := int(x / TWO_PI + (x >= 0.0 ? 0.5 : -0.5))
	r := x - f64(n) * TWO_PI
	if r > PI * 0.5 {
		r = PI - r
	} else if r < -PI * 0.5 {
		r = -PI - r
	}
	r2 := r * r
	return r * (1.0 + r2 * (-1.0 / 6.0 + r2 * (1.0 / 120.0 + r2 * (-1.0 / 5040.0 + r2 * (1.0 / 362880.0 - r2 / 39916800.0)))))
}

w_cos :: proc "contextless" (x: f64) -> f64 {
	return w_sin(x + PI * 0.5)
}
