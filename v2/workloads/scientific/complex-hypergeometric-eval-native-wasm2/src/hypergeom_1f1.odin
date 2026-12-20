package main

// Confluent hypergeometric function M(a, b, z) = 1F1(a; b; z).
hyp1f1_series :: proc "contextless" (a, b, z: C128) -> C128 {
	sum := c128(1.0)
	term := c128(1.0)
	for k := 1; k <= 260; k += 1 {
		fk := f64(k - 1)
		num := cadd(a, c128(fk))
		den := cmul(cadd(b, c128(fk)), c128(f64(k)))
		term = cmul(term, cdiv(cmul(num, z), den))
		sum = cadd(sum, term)
		if k > 4 && cabs(term) < 1e-16 * r_max(1.0, cabs(sum)) {
			break
		}
	}
	return sum
}

hyp1f1_asymp :: proc "contextless" (a, b, z: C128) -> C128 {
	// DLMF 13.7.2 asymptotic expansion for large |z| with optimal truncation:
	// M(a, b, z) ~ Gamma(b)/Gamma(a) * e^z * z^(a-b) * S1 + Gamma(b)/Gamma(b-a) * (-z)^(-a) * S2
	b_minus_a := csub(b, a)
	one_minus_a := csub(c128(1.0), a)
	one_plus_a_minus_b := cadd(c128(1.0), csub(a, b))
	inv_z := cdiv(c128(1.0), z)
	neg_inv_z := cneg(inv_z)

	// Series 1: 2F0(b - a, 1 - a; 1/z) truncated before divergence
	s1 := c128(1.0)
	t1 := c128(1.0)
	prev1: f64 = 1.0e300
	for k := 1; k <= 60; k += 1 {
		fk := f64(k - 1)
		factor := cmul(cadd(b_minus_a, c128(fk)), cadd(one_minus_a, c128(fk)))
		next_t := cmul(t1, cscale(cmul(factor, inv_z), 1.0 / f64(k)))
		mag := cabs(next_t)
		if mag > prev1 && k > 3 do break
		prev1 = mag
		t1 = next_t
		s1 = cadd(s1, t1)
		if mag < 1e-16 * cabs(s1) do break
	}

	// Series 2: 2F0(a, 1 + a - b; -1/z)
	s2 := c128(1.0)
	t2 := c128(1.0)
	prev2: f64 = 1.0e300
	for k := 1; k <= 60; k += 1 {
		fk := f64(k - 1)
		factor := cmul(cadd(a, c128(fk)), cadd(one_plus_a_minus_b, c128(fk)))
		next_t := cmul(t2, cscale(cmul(factor, neg_inv_z), 1.0 / f64(k)))
		mag := cabs(next_t)
		if mag > prev2 && k > 3 do break
		prev2 = mag
		t2 = next_t
		s2 = cadd(s2, t2)
		if mag < 1e-16 * cabs(s2) do break
	}

	lg_b := clgamma(b)
	total := c128(0.0)

	if nonpos_a, _ := is_nonpos_int(a); !nonpos_a {
		log_pref1 := cadd(csub(lg_b, clgamma(a)), cadd(z, cmul(csub(a, b), clog(z))))
		total = cadd(total, cmul(cexp(log_pref1), s1))
	}

	if nonpos_ba, _ := is_nonpos_int(b_minus_a); !nonpos_ba {
		// (-z)^(-a) using principal phase (-z = e^{-i pi sign(Im z)} z when Im z != 0)
		neg_z := cneg(z)
		log_pref2 := csub(csub(lg_b, clgamma(b_minus_a)), cmul(a, clog(neg_z)))
		total = cadd(total, cmul(cexp(log_pref2), s2))
	}

	return total
}

hyp1f1 :: proc "contextless" (a, b, z: C128) -> C128 {
	if is_poly, deg := is_nonpos_int(a); is_poly {
		sum := c128(1.0)
		term := c128(1.0)
		for k := 1; k <= deg; k += 1 {
			fk := f64(k - 1)
			num := cadd(a, c128(fk))
			den := cmul(cadd(b, c128(fk)), c128(f64(k)))
			term = cmul(term, cdiv(cmul(num, z), den))
			sum = cadd(sum, term)
		}
		return sum
	}

	az := cabs(z)
	if az > 32.0 {
		return hyp1f1_asymp(a, b, z)
	}
	if z.re < 0.0 {
		// Kummer transformation: 1F1(a, b, z) = e^z * 1F1(b - a, b, -z)
		return cmul(cexp(z), hyp1f1_series(csub(b, a), b, cneg(z)))
	}
	return hyp1f1_series(a, b, z)
}
