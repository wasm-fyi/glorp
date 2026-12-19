package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692
HALF_PI :: 1.57079632679489661923

sw_abs :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

sw_clamp :: proc "contextless" (x, lo, hi: f64) -> f64 {
	if x < lo do return lo
	if x > hi do return hi
	return x
}

sw_sqrt :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	g := x > 1.0 ? x * 0.5 : 1.0
	for i := 0; i < 14; i += 1 {
		g = 0.5 * (g + x / g)
	}
	return g
}

sw_wrap_angle :: proc "contextless" (a: f64) -> f64 {
	k := i64(a / TWO_PI)
	r := a - f64(k) * TWO_PI
	for r > PI {
		r -= TWO_PI
	}
	for r < -PI {
		r += TWO_PI
	}
	return r
}

sw_sin :: proc "contextless" (x: f64) -> f64 {
	r := sw_wrap_angle(x)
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

sw_cos :: proc "contextless" (x: f64) -> f64 {
	return sw_sin(x + HALF_PI)
}

sw_atan_unit :: proc "contextless" (z: f64) -> f64 {
	// Range reduction into [0, tan(pi/12)] (~0.268) via pi/6 identity for < 1e-12 accuracy
	SQRT3 :: 1.7320508075688772
	TAN_PI_12 :: 0.2679491924311227
	PI_6 :: 0.5235987755982989
	t := z
	offset := 0.0
	if t > TAN_PI_12 {
		t = (t * SQRT3 - 1.0) / (SQRT3 + t)
		offset = PI_6
	}
	t2 := t * t
	poly := t * (1.0 - t2 * (1.0/3.0 - t2 * (1.0/5.0 - t2 * (1.0/7.0 - t2 * (1.0/9.0 - t2 * (1.0/11.0 - t2 / 13.0))))))
	return offset + poly
}

sw_atan2 :: proc "contextless" (y, x: f64) -> f64 {
	if x == 0.0 && y == 0.0 do return 0.0
	ax := sw_abs(x)
	ay := sw_abs(y)
	a: f64
	if ax >= ay {
		a = sw_atan_unit(ay / ax)
	} else {
		a = HALF_PI - sw_atan_unit(ax / ay)
	}
	if x < 0.0 do a = PI - a
	if y < 0.0 do a = -a
	return a
}
