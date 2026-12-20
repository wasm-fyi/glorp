package main

// Deterministic IEEE-754 freestanding math helpers (zero host imports, bit-exact across engines).

PI      :: 3.14159265358979323846
HALF_PI :: 1.57079632679489661923
TWO_PI  :: 6.28318530717958647692
DEG2RAD :: PI / 180.0
RAD2DEG :: 180.0 / PI

m_abs :: #force_inline proc "contextless" (x: f64) -> f64 {
	return x < 0 ? -x : x
}

m_sqrt :: proc "contextless" (x: f64) -> f64 {
	if x <= 0 do return 0
	y := x
	if y > 1.0 {
		y *= 0.5
	}
	for _ in 0 ..< 24 {
		y = 0.5 * (y + x / y)
	}
	return y
}

m_floor :: #force_inline proc "contextless" (x: f64) -> f64 {
	i := i64(x)
	fi := f64(i)
	return x < fi ? fi - 1.0 : fi
}

m_round_i32 :: #force_inline proc "contextless" (x: f64) -> i32 {
	return x >= 0 ? i32(x + 0.5) : i32(x - 0.5)
}

m_sin :: proc "contextless" (x_in: f64) -> f64 {
	k := m_floor((x_in + PI) / TWO_PI)
	x := x_in - k * TWO_PI
	if x > HALF_PI {
		x = PI - x
	} else if x < -HALF_PI {
		x = -PI - x
	}
	x2 := x * x
	term := x
	sum := x
	for i in 1 ..= 10 {
		term *= -x2 / f64((2 * i) * (2 * i + 1))
		sum += term
	}
	return sum
}

m_cos :: proc "contextless" (x: f64) -> f64 {
	return m_sin(x + HALF_PI)
}

m_atan :: proc "contextless" (x_in: f64) -> f64 {
	neg := x_in < 0
	x := neg ? -x_in : x_in
	inv := x > 1.0
	if inv {
		x = 1.0 / x
	}
	SQRT3 :: 1.73205080756887729352
	shifted := false
	if x > 0.2679491924311227 {
		x = (SQRT3 * x - 1.0) / (SQRT3 + x)
		shifted = true
	}
	x2 := x * x
	term := x
	sum := x
	for i in 1 ..= 11 {
		term *= -x2
		sum += term / f64(2 * i + 1)
	}
	if shifted {
		sum += PI / 6.0
	}
	if inv {
		sum = HALF_PI - sum
	}
	return neg ? -sum : sum
}

m_atan2 :: proc "contextless" (y, x: f64) -> f64 {
	if x > 0 do return m_atan(y / x)
	if x < 0 {
		if y >= 0 do return m_atan(y / x) + PI
		return m_atan(y / x) - PI
	}
	if y > 0 do return HALF_PI
	if y < 0 do return -HALF_PI
	return 0
}

m_asin :: proc "contextless" (x: f64) -> f64 {
	if x >= 1.0 do return HALF_PI
	if x <= -1.0 do return -HALF_PI
	return m_atan2(x, m_sqrt(1.0 - x * x))
}
