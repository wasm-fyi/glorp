package main

PI :: 3.14159265358979323846
LN2 :: 0.69314718055994530942
SQRT2 :: 1.41421356237309504880
INV_SQRT2 :: 0.70710678118654752440
INV_SQRT_2PI :: 0.39894228040143267794
// Broadie-Glasserman (1997) beta = -zeta(1/2) / sqrt(2*pi)
BG_BETA :: 0.5825972579134572

m_abs :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

m_max :: proc "contextless" (a, b: f64) -> f64 {
	return a > b ? a : b
}

m_min :: proc "contextless" (a, b: f64) -> f64 {
	return a < b ? a : b
}

m_sqrt :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	g := x > 1.0 ? x * 0.5 : 1.0
	for i := 0; i < 16; i += 1 {
		g = 0.5 * (g + x / g)
	}
	return g
}

m_exp :: proc "contextless" (x: f64) -> f64 {
	cx := x
	if cx > 60.0 do cx = 60.0
	if cx < -60.0 do return 0.0
	k := i32(cx / LN2 + (cx >= 0.0 ? 0.5 : -0.5))
	r := cx - f64(k) * LN2
	term := 1.0
	sum := 1.0
	for i := 1; i <= 16; i += 1 {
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

m_ln :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return -1e30
	m := x
	k := 0
	for m >= SQRT2 {
		m *= 0.5
		k += 1
	}
	for m < INV_SQRT2 {
		m *= 2.0
		k -= 1
	}
	u := (m - 1.0) / (m + 1.0)
	u2 := u * u
	p := u
	sum := u
	for n := 3; n <= 15; n += 2 {
		p *= u2
		sum += p / f64(n)
	}
	return 2.0 * sum + f64(k) * LN2
}

m_round_i32 :: proc "contextless" (x: f64) -> i32 {
	if x >= 0.0 {
		return i32(x + 0.5)
	}
	return i32(x - 0.5)
}

// High-accuracy cumulative standard normal distribution (Abramowitz & Stegun 26.2.17)
m_norm_cdf :: proc "contextless" (x: f64) -> f64 {
	ax := m_abs(x)
	t := 1.0 / (1.0 + 0.2316419 * ax)
	poly := (((((1.330274429 * t - 1.821255978) * t + 1.781477937) * t - 0.356563782) * t + 0.319381530) * t)
	pdf := INV_SQRT_2PI * m_exp(-0.5 * ax * ax)
	c := 1.0 - pdf * poly
	if x >= 0.0 do return c
	return 1.0 - c
}
