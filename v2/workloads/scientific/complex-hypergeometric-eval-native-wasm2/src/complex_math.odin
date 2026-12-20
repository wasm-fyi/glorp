package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692
HALF_PI :: 1.57079632679489661923
LN2 :: 0.69314718055994530942
SQRT2 :: 1.41421356237309504880
INV_SQRT2 :: 0.70710678118654752440

C128 :: struct {
	re: f64,
	im: f64,
}

r_abs :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

r_max :: proc "contextless" (a, b: f64) -> f64 {
	return a >= b ? a : b
}

r_min :: proc "contextless" (a, b: f64) -> f64 {
	return a <= b ? a : b
}

r_floor :: proc "contextless" (x: f64) -> f64 {
	i := i64(x)
	f := f64(i)
	if f > x do return f - 1.0
	return f
}

r_round :: proc "contextless" (x: f64) -> f64 {
	return x >= 0.0 ? r_floor(x + 0.5) : -r_floor(-x + 0.5)
}

r_sqrt :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	bits := transmute(u64)x
	guess := (bits >> 1) + 0x1ff8000000000000
	y := transmute(f64)guess
	for i := 0; i < 6; i += 1 {
		y = 0.5 * (y + x / y)
	}
	return y
}

r_reduce_pi :: proc "contextless" (x: f64) -> f64 {
	k := r_round(x / TWO_PI)
	r := x - k * TWO_PI
	for r > PI do r -= TWO_PI
	for r < -PI do r += TWO_PI
	return r
}

r_sin :: proc "contextless" (x: f64) -> f64 {
	r := r_reduce_pi(x)
	if r > HALF_PI {
		r = PI - r
	} else if r < -HALF_PI {
		r = -PI - r
	}
	r2 := r * r
	term := r
	sum := r
	for k := 1; k <= 12; k += 1 {
		term *= -r2 / f64((2 * k) * (2 * k + 1))
		sum += term
		if r_abs(term) < 1e-17 * r_abs(sum) do break
	}
	return sum
}

r_cos :: proc "contextless" (x: f64) -> f64 {
	return r_sin(x + HALF_PI)
}

r_exp :: proc "contextless" (x: f64) -> f64 {
	if x > 700.0 do return 1.0e304
	if x < -700.0 do return 0.0
	k := i32(r_round(x / LN2))
	r := x - f64(k) * LN2
	term := 1.0
	sum := 1.0
	for i := 1; i <= 20; i += 1 {
		term *= r / f64(i)
		sum += term
		if r_abs(term) < 1e-17 * r_abs(sum) do break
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

r_log :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return -1.0e300
	m := x
	k: i32 = 0
	for m >= SQRT2 {
		m *= 0.5
		k += 1
	}
	for m < INV_SQRT2 {
		m *= 2.0
		k -= 1
	}
	t := (m - 1.0) / (m + 1.0)
	t2 := t * t
	p := t
	sum := t
	for n := 1; n <= 16; n += 1 {
		p *= t2
		term := p / f64(2 * n + 1)
		sum += term
		if r_abs(term) < 1e-17 do break
	}
	return 2.0 * sum + f64(k) * LN2
}

r_atan :: proc "contextless" (x: f64) -> f64 {
	sign := 1.0
	ax := x
	if ax < 0.0 {
		sign = -1.0
		ax = -ax
	}
	if ax > 1.0 {
		return sign * (HALF_PI - r_atan(1.0 / ax))
	}
	// Further reduce onto [-tan(pi/12), tan(pi/12)] using atan(x) = pi/6 + atan((sqrt(3)*x - 1)/(sqrt(3) + x))
	SQRT3 :: 1.73205080756887729353
	TAN_PI_12 :: 0.26794919243112270647
	offset := 0.0
	u := ax
	if u > TAN_PI_12 {
		u = (SQRT3 * ax - 1.0) / (SQRT3 + ax)
		offset = PI / 6.0
	}
	u2 := u * u
	term := u
	sum := u
	for k := 1; k <= 14; k += 1 {
		term *= -u2
		delta := term / f64(2 * k + 1)
		sum += delta
		if r_abs(delta) < 1e-17 do break
	}
	return sign * (offset + sum)
}

r_atan2 :: proc "contextless" (y, x: f64) -> f64 {
	if x > 0.0 do return r_atan(y / x)
	if x < 0.0 {
		if y >= 0.0 do return r_atan(y / x) + PI
		return r_atan(y / x) - PI
	}
	if y > 0.0 do return HALF_PI
	if y < 0.0 do return -HALF_PI
	return 0.0
}

c128 :: proc "contextless" (re: f64, im: f64 = 0.0) -> C128 {
	return C128{re, im}
}

cadd :: proc "contextless" (a, b: C128) -> C128 {
	return C128{a.re + b.re, a.im + b.im}
}

csub :: proc "contextless" (a, b: C128) -> C128 {
	return C128{a.re - b.re, a.im - b.im}
}

cneg :: proc "contextless" (a: C128) -> C128 {
	return C128{-a.re, -a.im}
}

cmul :: proc "contextless" (a, b: C128) -> C128 {
	return C128{a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re}
}

cscale :: proc "contextless" (a: C128, s: f64) -> C128 {
	return C128{a.re * s, a.im * s}
}

cabs :: proc "contextless" (a: C128) -> f64 {
	ar := r_abs(a.re)
	ai := r_abs(a.im)
	if ar < ai {
		ar, ai = ai, ar
	}
	if ar == 0.0 do return 0.0
	t := ai / ar
	return ar * r_sqrt(1.0 + t * t)
}

cdiv :: proc "contextless" (a, b: C128) -> C128 {
	if r_abs(b.re) >= r_abs(b.im) {
		r := b.im / b.re
		den := b.re + b.im * r
		return C128{(a.re + a.im * r) / den, (a.im - a.re * r) / den}
	}
	r := b.re / b.im
	den := b.im + b.re * r
	return C128{(a.re * r + a.im) / den, (a.im * r - a.re) / den}
}

cexp :: proc "contextless" (z: C128) -> C128 {
	e := r_exp(z.re)
	return C128{e * r_cos(z.im), e * r_sin(z.im)}
}

clog :: proc "contextless" (z: C128) -> C128 {
	return C128{r_log(cabs(z)), r_atan2(z.im, z.re)}
}

cpow :: proc "contextless" (z, w: C128) -> C128 {
	if cabs(z) == 0.0 {
		if w.re > 0.0 do return C128{0.0, 0.0}
		return C128{1.0, 0.0}
	}
	return cexp(cmul(w, clog(z)))
}

csin :: proc "contextless" (z: C128) -> C128 {
	ep := r_exp(z.im)
	em := r_exp(-z.im)
	ch := 0.5 * (ep + em)
	sh := 0.5 * (ep - em)
	return C128{r_sin(z.re) * ch, r_cos(z.re) * sh}
}

LANCZOS_G :: 7.0
LANCZOS_P := [9]f64{
	0.99999999999980993,
	676.5203681218851,
	-1259.1392167224028,
	771.32342877765313,
	-176.61502916214059,
	12.507343278686905,
	-0.13857109526572012,
	9.9843695780195716e-6,
	1.5056327351493116e-7,
}

clgamma :: proc "contextless" (z: C128) -> C128 {
	LN_SQRT_2PI :: 0.91893853320467274178
	if z.re < 0.5 {
		// log(pi) - log(sin(pi*z)) - lgamma(1 - z)
		pi_z := cscale(z, PI)
		refl := csub(c128(r_log(PI)), clog(csin(pi_z)))
		return csub(refl, clgamma(csub(c128(1.0), z)))
	}
	zm1 := csub(z, c128(1.0))
	x := c128(LANCZOS_P[0])
	for i := 1; i < 9; i += 1 {
		x = cadd(x, cdiv(c128(LANCZOS_P[i]), cadd(zm1, c128(f64(i)))))
	}
	t := cadd(zm1, c128(LANCZOS_G + 0.5))
	res := cadd(c128(LN_SQRT_2PI), cmul(cadd(zm1, c128(0.5)), clog(t)))
	res = csub(res, t)
	res = cadd(res, clog(x))
	return res
}

cgamma :: proc "contextless" (z: C128) -> C128 {
	return cexp(clgamma(z))
}

is_nonpos_int :: proc "contextless" (z: C128) -> (bool, int) {
	if r_abs(z.im) > 1e-12 do return false, 0
	r := r_round(z.re)
	if r <= 0.0 && r_abs(z.re - r) < 1e-12 {
		return true, int(-r)
	}
	return false, 0
}

dist_to_int :: proc "contextless" (z: C128) -> f64 {
	r := r_round(z.re)
	return cabs(C128{z.re - r, z.im})
}
