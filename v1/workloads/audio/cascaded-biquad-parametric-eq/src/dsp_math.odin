package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692
HALF_PI :: 1.57079632679489661923
LN2 :: 0.69314718055994530942
LN10 :: 2.30258509299404568402

dsp_abs :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

dsp_abs_f32 :: proc "contextless" (x: f32) -> f32 {
	return x < 0.0 ? -x : x
}

dsp_clamp_f32 :: proc "contextless" (x, lo, hi: f32) -> f32 {
	if x < lo do return lo
	if x > hi do return hi
	return x
}

dsp_sqrt :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	g := x > 1.0 ? x * 0.5 : 1.0
	for i := 0; i < 12; i += 1 {
		g = 0.5 * (g + x / g)
	}
	return g
}

dsp_reduce_pi :: proc "contextless" (x: f64) -> f64 {
	k := i64(x / TWO_PI)
	r := x - f64(k) * TWO_PI
	for r > PI {
		r -= TWO_PI
	}
	for r < -PI {
		r += TWO_PI
	}
	return r
}

dsp_sin :: proc "contextless" (x: f64) -> f64 {
	r := dsp_reduce_pi(x)
	if r > HALF_PI {
		r = PI - r
	} else if r < -HALF_PI {
		r = -PI - r
	}
	r2 := r * r
	term := r
	sum := r
	for k := 1; k <= 9; k += 1 {
		term *= -r2 / f64((2 * k) * (2 * k + 1))
		sum += term
	}
	return sum
}

dsp_cos :: proc "contextless" (x: f64) -> f64 {
	return dsp_sin(x + HALF_PI)
}

dsp_exp :: proc "contextless" (x: f64) -> f64 {
	cx := x
	if cx > 40.0 do cx = 40.0
	if cx < -40.0 do return 0.0
	k := i32(cx / LN2 + (cx >= 0.0 ? 0.5 : -0.5))
	r := cx - f64(k) * LN2
	term := 1.0
	sum := 1.0
	for i := 1; i <= 14; i += 1 {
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

dsp_pow10 :: proc "contextless" (x: f64) -> f64 {
	return dsp_exp(x * LN10)
}
