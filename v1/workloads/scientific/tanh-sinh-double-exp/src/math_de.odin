package main

PI :: 3.14159265358979323846
HALF_PI :: 1.57079632679489661923
TWO_PI :: 6.28318530717958647692
LN2 :: 0.69314718055994530942
SQRT2 :: 1.41421356237309504880
SQRT_HALF :: 0.70710678118654752440

de_abs :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

de_sqrt :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	m := x
	scale := 1.0
	for m >= 4.0 {
		m *= 0.25
		scale *= 2.0
	}
	for m < 0.25 {
		m *= 4.0
		scale *= 0.5
	}
	g := 0.5 * (1.0 + m)
	for i := 0; i < 8; i += 1 {
		g = 0.5 * (g + m / g)
	}
	return g * scale
}

de_exp :: proc "contextless" (x: f64) -> f64 {
	if x > 700.0 do return 1.0e300
	if x < -700.0 do return 0.0
	k := i32(x / LN2 + (x >= 0.0 ? 0.5 : -0.5))
	r := x - f64(k) * LN2
	term := 1.0
	sum := 1.0
	for i := 1; i <= 18; i += 1 {
		term *= r / f64(i)
		sum += term
	}
	for k > 0 {
		sum *= 2.0
		k -= 1
	}
	for k < 0 {
		sum *= 0.5
		k += 1
	}
	return sum
}

de_log :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return -1.0e300
	m := x
	e: i32 = 0
	for m > SQRT2 {
		m *= 0.5
		e += 1
	}
	for m < SQRT_HALF {
		m *= 2.0
		e -= 1
	}
	u := (m - 1.0) / (m + 1.0)
	u2 := u * u
	term := u
	sum := u
	for k := 1; k <= 12; k += 1 {
		term *= u2
		sum += term / f64(2 * k + 1)
	}
	return 2.0 * sum + f64(e) * LN2
}

de_pow :: proc "contextless" (base, exponent: f64) -> f64 {
	if base <= 0.0 do return 0.0
	return de_exp(exponent * de_log(base))
}

de_sin :: proc "contextless" (x: f64) -> f64 {
	k := i64(x / TWO_PI)
	r := x - f64(k) * TWO_PI
	for r > PI {
		r -= TWO_PI
	}
	for r < -PI {
		r += TWO_PI
	}
	if r > HALF_PI {
		r = PI - r
	} else if r < -HALF_PI {
		r = -PI - r
	}
	r2 := r * r
	term := r
	sum := r
	for n := 1; n <= 11; n += 1 {
		term *= -r2 / f64((2 * n) * (2 * n + 1))
		sum += term
	}
	return sum
}

de_cos :: proc "contextless" (x: f64) -> f64 {
	return de_sin(x + HALF_PI)
}

de_sinh :: proc "contextless" (x: f64) -> f64 {
	if de_abs(x) < 1.0e-5 {
		x2 := x * x
		return x * (1.0 + x2 / 6.0 * (1.0 + x2 / 20.0))
	}
	return 0.5 * (de_exp(x) - de_exp(-x))
}

de_cosh :: proc "contextless" (x: f64) -> f64 {
	return 0.5 * (de_exp(x) + de_exp(-x))
}
