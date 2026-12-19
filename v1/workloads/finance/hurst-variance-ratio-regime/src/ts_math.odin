package main

LN2 :: 0.69314718055994530942

abs_f64 :: #force_inline proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

sqrt_f64 :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 { return 0.0 }
	g := x > 1.0 ? x * 0.5 : 1.0
	for _ in 0 ..< 14 {
		g = 0.5 * (g + x / g)
	}
	return g
}

ln_f64 :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 { return -40.0 }
	k := 0
	m := x
	for m >= 1.4142135623730951 {
		m *= 0.5
		k += 1
	}
	for m < 0.7071067811865476 {
		m *= 2.0
		k -= 1
	}
	u := (m - 1.0) / (m + 1.0)
	u2 := u * u
	term := u
	sum := u
	for n in 1 ..= 11 {
		term *= u2
		sum += term / f64(2 * n + 1)
	}
	return 2.0 * sum + f64(k) * LN2
}

OlsLine :: struct {
	slope:     f64,
	intercept: f64,
	r_squared: f64,
}

fit_ols_line :: proc "contextless" (xs: []f64, ys: []f64, n: int) -> OlsLine {
	sx := 0.0
	sy := 0.0
	for i in 0 ..< n {
		sx += xs[i]
		sy += ys[i]
	}
	mx := sx / f64(n)
	my := sy / f64(n)

	sxx := 0.0
	sxy := 0.0
	syy := 0.0
	for i in 0 ..< n {
		dx := xs[i] - mx
		dy := ys[i] - my
		sxx += dx * dx
		sxy += dx * dy
		syy += dy * dy
	}
	slope := sxx > 1e-18 ? (sxy / sxx) : 0.5
	intercept := my - slope * mx
	r2 := (sxx > 1e-18 && syy > 1e-18) ? ((sxy * sxy) / (sxx * syy)) : 0.0
	return OlsLine{slope = slope, intercept = intercept, r_squared = r2}
}
