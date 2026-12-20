package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692
HALF_PI :: 1.57079632679489661923

m_abs :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

m_clamp :: proc "contextless" (x, lo, hi: f64) -> f64 {
	if x < lo do return lo
	if x > hi do return hi
	return x
}

m_sqrt :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	g := x > 1.0 ? x * 0.5 : 1.0
	for i := 0; i < 16; i += 1 {
		g = 0.5 * (g + x / g)
	}
	return g
}

m_ceil_i32 :: proc "contextless" (x: f64) -> i32 {
	i := i32(x)
	if f64(i) < x {
		return i + 1
	}
	return i
}

m_reduce_pi :: proc "contextless" (x: f64) -> f64 {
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

m_sin :: proc "contextless" (x: f64) -> f64 {
	r := m_reduce_pi(x)
	if r > HALF_PI {
		r = PI - r
	} else if r < -HALF_PI {
		r = -PI - r
	}
	r2 := r * r
	term := r
	sum := r
	for k := 1; k <= 10; k += 1 {
		term *= -r2 / f64((2 * k) * (2 * k + 1))
		sum += term
	}
	return sum
}

m_cos :: proc "contextless" (x: f64) -> f64 {
	return m_sin(x + HALF_PI)
}

m_tan :: proc "contextless" (x: f64) -> f64 {
	c := m_cos(x)
	if m_abs(c) < 1e-12 do return 0.0
	return m_sin(x) / c
}

m_atan :: proc "contextless" (z: f64) -> f64 {
	if z < 0.0 do return -m_atan(-z)
	if z > 1.0 do return HALF_PI - m_atan(1.0 / z)
	// Polynomial / series for z in [0, 1]; reduce around tan(pi/12) for fast convergence
	if z > 0.2679491924311227 {
		// atan(z) = pi/6 + atan((z*sqrt(3) - 1) / (sqrt(3) + z))
		s3 := 1.7320508075688772
		u := (z * s3 - 1.0) / (s3 + z)
		return (PI / 6.0) + m_atan(u)
	}
	z2 := z * z
	term := z
	sum := z
	for k := 1; k <= 11; k += 1 {
		term *= -z2
		sum += term / f64(2 * k + 1)
	}
	return sum
}

m_atan2 :: proc "contextless" (y, x: f64) -> f64 {
	if x > 0.0 do return m_atan(y / x)
	if x < 0.0 {
		if y >= 0.0 do return m_atan(y / x) + PI
		return m_atan(y / x) - PI
	}
	if y > 0.0 do return HALF_PI
	if y < 0.0 do return -HALF_PI
	return 0.0
}

m_acos :: proc "contextless" (x: f64) -> f64 {
	cx := m_clamp(x, -1.0, 1.0)
	if cx >= 1.0 do return 0.0
	if cx <= -1.0 do return PI
	return m_atan2(m_sqrt(1.0 - cx * cx), cx)
}
