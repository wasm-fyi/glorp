package main

// Pure IEEE-754 f64 math implementations for freestanding_wasm32 (zero host imports).

pure_exp :: proc "contextless" (x: f64) -> f64 {
	if x < -708.0 {
		return 0.0
	}
	if x > 709.0 {
		return 1.0e308
	}
	INV_LN2 :: 1.44269504088896340736
	kf := i64(x * INV_LN2 + (0.5 if x >= 0.0 else -0.5))
	k := f64(kf)
	r := (x - k * 0.69314718036912381649) - k * 1.90821492927058770002e-10
	p := 1.0 + r * (1.0 + r * (0.5 + r * (0.16666666666666666 + r * (0.041666666666666664 +
		r * (0.008333333333333333 + r * (0.001388888888888889 + r * (0.0001984126984126984 +
		r * (0.0000248015873015873 + r * 2.7557319223985893e-6))))))))
	exp_bits := u64(kf + 1023) << 52
	return p * transmute(f64)exp_bits
}

pure_ln :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 {
		return -1.0e300
	}
	LN2 :: 0.69314718055994530942
	bits := transmute(u64)x
	exp_raw := i64((bits >> 52) & 0x7FF)
	k := exp_raw - 1023
	mant_bits := (bits & 0x000FFFFFFFFFFFFF) | 0x3FF0000000000000
	m := transmute(f64)mant_bits
	kd := f64(k)
	if m > 1.4142135623730951 {
		m *= 0.5
		kd += 1.0
	}
	u := (m - 1.0) / (m + 1.0)
	u2 := u * u
	poly := 1.0 + u2 * (0.3333333333333333 + u2 * (0.2 + u2 * (0.14285714285714285 +
		u2 * (0.1111111111111111 + u2 * (0.09090909090909091 + u2 * (0.07692307692307693 + u2 * 0.06666666666666667))))))
	return kd * LN2 + 2.0 * u * poly
}

pure_cbrt :: proc "contextless" (x: f64) -> f64 {
	if x == 0.0 {
		return 0.0
	}
	sign := 1.0
	a := x
	if a < 0.0 {
		sign = -1.0
		a = -a
	}
	return sign * pure_exp(pure_ln(a) / 3.0)
}

pure_cos :: proc "contextless" (x_in: f64) -> f64 {
	PI :: 3.14159265358979323846
	TWO_PI :: 6.28318530717958647692
	x := x_in
	for x > PI {
		x -= TWO_PI
	}
	for x < -PI {
		x += TWO_PI
	}
	sign := 1.0
	if x > PI * 0.5 {
		x = PI - x
		sign = -1.0
	} else if x < -PI * 0.5 {
		x = -PI - x
		sign = -1.0
	}
	x2 := x * x
	c := 1.0 + x2 * (-0.5 + x2 * (0.041666666666666664 + x2 * (-0.001388888888888889 +
		x2 * (0.0000248015873015873 - x2 * 2.7557319223985893e-7))))
	return sign * c
}
