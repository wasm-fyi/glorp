package main

GLICKO2_SCALE :: 173.7178
GLICKO2_TAU :: 0.5
GLICKO2_EPS :: 0.000001

GlickoPlayer :: struct {
	rating: f64,
	rd:     f64,
	vol:    f64,
}

GlickoMatch :: struct {
	opp_rating: f64,
	opp_rd:     f64,
	score:      f64, // 1.0 = win, 0.5 = draw, 0.0 = loss
}

glicko_g :: proc "contextless" (phi: f64) -> f64 {
	return 1.0 / m_sqrt(1.0 + 3.0 * phi * phi / (PI * PI))
}

glicko_E :: proc "contextless" (mu, mu_j, phi_j: f64) -> f64 {
	return 1.0 / (1.0 + m_exp(-glicko_g(phi_j) * (mu - mu_j)))
}

glicko_f :: proc "contextless" (x, delta, phi, v, a, tau: f64) -> f64 {
	ex := m_exp(x)
	d2 := delta * delta
	p2 := phi * phi
	pv_ex := p2 + v + ex
	t1 := (ex * (d2 - p2 - v - ex)) / (2.0 * pv_ex * pv_ex)
	t2 := (x - a) / (tau * tau)
	return t1 - t2
}

glicko2_update :: proc "contextless" (p: GlickoPlayer, matches: []GlickoMatch) -> GlickoPlayer {
	mu := (p.rating - 1500.0) / GLICKO2_SCALE
	phi := p.rd / GLICKO2_SCALE
	sigma := p.vol

	if len(matches) == 0 {
		phi_star := m_sqrt(phi * phi + sigma * sigma)
		return GlickoPlayer{p.rating, phi_star * GLICKO2_SCALE, sigma}
	}

	// Steps 3 & 4: Compute estimated variance v and delta
	inv_v := 0.0
	delta_sum := 0.0
	for i := 0; i < len(matches); i += 1 {
		m := matches[i]
		mu_j := (m.opp_rating - 1500.0) / GLICKO2_SCALE
		phi_j := m.opp_rd / GLICKO2_SCALE
		g_j := glicko_g(phi_j)
		e_j := glicko_E(mu, mu_j, phi_j)
		inv_v += g_j * g_j * e_j * (1.0 - e_j)
		delta_sum += g_j * (m.score - e_j)
	}
	v := 1.0 / m_max(inv_v, 1e-12)
	delta := v * delta_sum

	// Step 5: Illinois-algorithm volatility convergence
	a := m_ln(sigma * sigma)
	A := a
	B := 0.0
	if delta * delta > phi * phi + v {
		B = m_ln(delta * delta - phi * phi - v)
	} else {
		k := 1
		for glicko_f(a - f64(k) * GLICKO2_TAU, delta, phi, v, a, GLICKO2_TAU) < 0.0 {
			k += 1
			if k > 64 do break
		}
		B = a - f64(k) * GLICKO2_TAU
	}

	fA := glicko_f(A, delta, phi, v, a, GLICKO2_TAU)
	fB := glicko_f(B, delta, phi, v, a, GLICKO2_TAU)

	for iter := 0; iter < 64 && m_abs(B - A) > GLICKO2_EPS; iter += 1 {
		denom := fB - fA
		if m_abs(denom) < 1e-15 do break
		C := A + (A - B) * fA / denom
		fC := glicko_f(C, delta, phi, v, a, GLICKO2_TAU)
		if fC * fB <= 0.0 {
			A = B
			fA = fB
		} else {
			fA = fA * 0.5
		}
		B = C
		fB = fC
	}

	sigma_prime := m_exp(A * 0.5)

	// Steps 6, 7 & 8
	phi_star := m_sqrt(phi * phi + sigma_prime * sigma_prime)
	phi_prime := 1.0 / m_sqrt(1.0 / (phi_star * phi_star) + 1.0 / v)
	mu_prime := mu + phi_prime * phi_prime * delta_sum

	return GlickoPlayer{
		rating = mu_prime * GLICKO2_SCALE + 1500.0,
		rd     = phi_prime * GLICKO2_SCALE,
		vol    = sigma_prime,
	}
}
