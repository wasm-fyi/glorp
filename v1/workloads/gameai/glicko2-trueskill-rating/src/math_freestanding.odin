package main

PI :: 3.14159265358979323846
LN2 :: 0.69314718055994530942
SQRT2 :: 1.41421356237309504880
INV_SQRT_2PI :: 0.39894228040143267794

m_abs :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

m_max :: proc "contextless" (a, b: f64) -> f64 {
	return a > b ? a : b
}

m_sqrt :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	g := x
	if g > 1.0 do g *= 0.5
	for i := 0; i < 20; i += 1 {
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

m_ln :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return -60.0
	y := x
	k := 0
	for y >= SQRT2 {
		y *= 0.5
		k += 1
	}
	for y < 0.70710678118654752440 {
		y *= 2.0
		k -= 1
	}
	u := (y - 1.0) / (y + 1.0)
	u2 := u * u
	term := u
	sum := 0.0
	for i := 1; i <= 15; i += 2 {
		sum += term / f64(i)
		term *= u2
	}
	return 2.0 * sum + f64(k) * LN2
}

// Abramowitz & Stegun 7.1.26 erf approximation (< 1.5e-7 max error)
m_erf :: proc "contextless" (x: f64) -> f64 {
	sign := x < 0.0 ? -1.0 : 1.0
	ax := m_abs(x)
	t := 1.0 / (1.0 + 0.3275911 * ax)
	poly := (((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t)
	return sign * (1.0 - poly * m_exp(-ax * ax))
}

norm_pdf :: proc "contextless" (t: f64) -> f64 {
	return INV_SQRT_2PI * m_exp(-0.5 * t * t)
}

norm_cdf :: proc "contextless" (t: f64) -> f64 {
	return 0.5 * (1.0 + m_erf(t / SQRT2))
}

// TrueSkill truncated Gaussian additive mean update (win: diff > eps)
v_exceeds :: proc "contextless" (t, eps: f64) -> f64 {
	d := t - eps
	denom := norm_cdf(d)
	if denom < 1e-12 do return -d
	return norm_pdf(d) / denom
}

// TrueSkill truncated Gaussian multiplicative variance update (win: diff > eps)
w_exceeds :: proc "contextless" (t, eps: f64) -> f64 {
	d := t - eps
	v := v_exceeds(t, eps)
	return v * (v + d)
}

// TrueSkill truncated Gaussian additive mean update (draw: |diff| <= eps)
v_within :: proc "contextless" (t, eps: f64) -> f64 {
	at := m_abs(t)
	denom := norm_cdf(eps - at) - norm_cdf(-eps - at)
	if denom < 1e-12 {
		if t < 0.0 do return -t - eps
		return -t + eps
	}
	num := norm_pdf(-eps - at) - norm_pdf(eps - at)
	res := num / denom
	return t < 0.0 ? -res : res
}

// TrueSkill truncated Gaussian multiplicative variance update (draw: |diff| <= eps)
w_within :: proc "contextless" (t, eps: f64) -> f64 {
	at := m_abs(t)
	denom := norm_cdf(eps - at) - norm_cdf(-eps - at)
	if denom < 1e-12 do return 1.0
	vt := v_within(at, eps)
	num := (eps - at) * norm_pdf(eps - at) - (-eps - at) * norm_pdf(-eps - at)
	return vt * vt + num / denom
}
