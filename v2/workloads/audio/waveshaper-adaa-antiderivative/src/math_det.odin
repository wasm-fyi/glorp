package main

PI_D     :: 3.14159265358979323846
TWO_PI_D :: 6.28318530717958647692
LN2_D    :: 0.69314718055994530942
PI2_24_D :: 0.41123351671205660912 // pi^2 / 24

fabs_d :: #force_inline proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

sin_d :: proc "contextless" (x_in: f64) -> f64 {
	x := x_in
	k := i64(x / TWO_PI_D)
	x -= f64(k) * TWO_PI_D
	if x > PI_D { x -= TWO_PI_D }
	if x < -PI_D { x += TWO_PI_D }
	if x > PI_D * 0.5 {
		x = PI_D - x
	} else if x < -PI_D * 0.5 {
		x = -PI_D - x
	}
	x2 := x * x
	term := x
	sum := x
	for i := 1; i <= 9; i += 1 {
		term *= -x2 / f64((2 * i) * (2 * i + 1))
		sum += term
	}
	return sum
}

cos_d :: #force_inline proc "contextless" (x: f64) -> f64 {
	return sin_d(x + PI_D * 0.5)
}

exp_d :: proc "contextless" (x: f64) -> f64 {
	if x > 700.0 { return 1e300 }
	if x < -740.0 { return 0.0 }
	k := int(x / LN2_D + (x >= 0.0 ? 0.5 : -0.5))
	r := x - f64(k) * LN2_D
	term := 1.0
	sum := 1.0
	for i := 1; i <= 16; i += 1 {
		term *= r / f64(i)
		sum += term
	}
	scale := 1.0
	if k > 0 {
		for i := 0; i < k; i += 1 { scale *= 2.0 }
	} else if k < 0 {
		for i := 0; i < -k; i += 1 { scale *= 0.5 }
	}
	return sum * scale
}

ln_d :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 { return -1e9 }
	m := x
	e := 0
	for m >= 1.0 {
		m *= 0.5
		e += 1
	}
	for m < 0.5 {
		m *= 2.0
		e -= 1
	}
	if m < 0.7071067811865476 {
		m *= 2.0
		e -= 1
	}
	t := (m - 1.0) / (m + 1.0)
	t2 := t * t
	term := t
	sum := t
	for k := 1; k <= 14; k += 1 {
		term *= t2
		sum += term / f64(2 * k + 1)
	}
	return 2.0 * sum + f64(e) * LN2_D
}

/// ln(1 + u) accurate for small u in [0, 1]
log1p_d :: #force_inline proc "contextless" (u: f64) -> f64 {
	if u < 0.25 {
		// Alternating Taylor series for |u| < 0.25
		term := u
		sum := u
		for k := 2; k <= 14; k += 1 {
			term *= -u
			sum += term / f64(k)
		}
		return sum
	}
	return ln_d(1.0 + u)
}

tanh_d :: proc "contextless" (x: f64) -> f64 {
	if x > 18.0 { return 1.0 }
	if x < -18.0 { return -1.0 }
	ax := fabs_d(x)
	e2 := exp_d(-2.0 * ax)
	res := (1.0 - e2) / (1.0 + e2)
	return x < 0.0 ? -res : res
}

/// First antiderivative of tanh(x): F1(x) = ln(cosh(x)) = |x| + ln(1 + e^(-2|x|)) - ln(2)
tanh_F1 :: proc "contextless" (x: f64) -> f64 {
	ax := fabs_d(x)
	if ax > 20.0 {
		return ax - LN2_D
	}
	return ax + log1p_d(exp_d(-2.0 * ax)) - LN2_D
}

/// Dilogarithm Li2(-u) for u in [0, 1] via Landen's identity:
/// Li2(-u) = -Li2(u/(1+u)) - 0.5 * ln(1+u)^2, with w = u/(1+u) <= 0.5
dilog_neg :: proc "contextless" (u: f64) -> f64 {
	if u <= 1e-15 { return 0.0 }
	w := u / (1.0 + u)
	term := w
	sum := w
	for k := 2; k <= 18; k += 1 {
		term *= w
		sum += term / f64(k * k)
	}
	l := log1p_d(u)
	return -sum - 0.5 * l * l
}

/// Second antiderivative of tanh(x) normalized so F2(0) = 0 (odd function):
/// F2(x) = sgn(x) * (0.5*x^2 - |x|*ln(2) - 0.5*Li2(-e^(-2|x|)) - pi^2/24)
tanh_F2 :: proc "contextless" (x: f64) -> f64 {
	ax := fabs_d(x)
	if ax < 1e-6 {
		// Small-x Taylor: F2(x) = x^3/6 - x^5/60 + x^7/315
		x2 := x * x
		return x * x2 * (1.0 / 6.0 - x2 * (1.0 / 60.0 - x2 / 315.0))
	}
	u := ax > 20.0 ? 0.0 : exp_d(-2.0 * ax)
	val := 0.5 * ax * ax - ax * LN2_D - 0.5 * dilog_neg(u) - PI2_24_D
	return x < 0.0 ? -val : val
}
