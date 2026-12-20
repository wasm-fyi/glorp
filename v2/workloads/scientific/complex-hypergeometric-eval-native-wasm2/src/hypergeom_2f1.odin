package main

// Gauss hypergeometric function 2F1(a, b; c; z) across the entire complex z-plane.

hyp2f1_series :: proc "contextless" (a, b, c, z: C128) -> C128 {
	sum := c128(1.0)
	term := c128(1.0)
	for k := 1; k <= 300; k += 1 {
		fk := f64(k - 1)
		num := cmul(cadd(a, c128(fk)), cadd(b, c128(fk)))
		den := cmul(cadd(c, c128(fk)), c128(f64(k)))
		term = cmul(term, cdiv(cmul(num, z), den))
		sum = cadd(sum, term)
		if k > 4 && cabs(term) < 1e-16 * r_max(1.0, cabs(sum)) {
			break
		}
	}
	return sum
}

hyp2f1_series_with_deriv :: proc "contextless" (a, b, c, z: C128) -> (C128, C128) {
	f := hyp2f1_series(a, b, c, z)
	// d/dz 2F1(a,b;c;z) = (a*b/c) * 2F1(a+1, b+1; c+1; z)
	df := cmul(cdiv(cmul(a, b), c), hyp2f1_series(cadd(a, c128(1.0)), cadd(b, c128(1.0)), cadd(c, c128(1.0)), z))
	return f, df
}

// Taylor analytic continuation step using the Gauss ODE recurrence:
// z0*(1-z0)*(n+2)*(n+1)*w_{n+2} + (n+1)*((c - (a+b+1)*z0) + n*(1 - 2*z0))*w_{n+1} - (a+n)*(b+n)*w_n = 0
hyp2f1_ode_step :: proc "contextless" (a, b, c, z0, z1, w0, dw0: C128) -> (C128, C128) {
	dz := csub(z1, z0)
	one_m_z0 := csub(c128(1.0), z0)
	z0_omz0 := cmul(z0, one_m_z0)
	one_m_2z0 := csub(c128(1.0), cscale(z0, 2.0))
	abp1 := cadd(a, cadd(b, c128(1.0)))
	p_const := csub(c, cmul(abp1, z0))

	wn := w0
	wnp1 := dw0
	dz_pow := dz
	sum_w := cadd(wn, cmul(wnp1, dz))
	sum_dw := wnp1

	for n := 0; n < 180; n += 1 {
		fn := f64(n)
		// w_{n+2} = [ (a+n)*(b+n)*w_n - (n+1)*(p_const + n*(1-2*z0))*w_{n+1} ] / (z0*(1-z0)*(n+2)*(n+1))
		t_a := cmul(cmul(cadd(a, c128(fn)), cadd(b, c128(fn))), wn)
		mid_coeff := cadd(p_const, cscale(one_m_2z0, fn))
		t_b := cmul(cscale(mid_coeff, fn + 1.0), wnp1)
		den := cscale(z0_omz0, (fn + 2.0) * (fn + 1.0))
		wnp2 := cdiv(csub(t_a, t_b), den)

		dz_next := cmul(dz_pow, dz)
		term_w := cmul(wnp2, dz_next)
		term_dw := cmul(cscale(wnp2, fn + 2.0), dz_pow)
		sum_w = cadd(sum_w, term_w)
		sum_dw = cadd(sum_dw, term_dw)

		wn = wnp1
		wnp1 = wnp2
		dz_pow = dz_next

		if n > 6 && cabs(term_w) < 1e-16 * r_max(1.0, cabs(sum_w)) && cabs(term_dw) < 1e-16 * r_max(1.0, cabs(sum_dw)) {
			break
		}
	}
	return sum_w, sum_dw
}

// Analytic continuation along a path avoiding singularities 0 and 1, starting from |z_start| <= 0.45.
hyp2f1_ode_continue :: proc "contextless" (a, b, c, z: C128) -> C128 {
	// Start at z_s = 0.4 * (z / |z|), or shifted off real > 1 if near the branch cut [1, inf)
	az := cabs(z)
	dir := cscale(z, 1.0 / az)
	// Avoid hitting z=1 directly if z lies on (0.4, +inf) with |Im(z)| < 1e-12
	z_start := cscale(dir, 0.42)
	if z.re > 0.4 && r_abs(z.im) < 1e-10 {
		z_start = C128{0.3, 0.28}
	}
	w, dw := hyp2f1_series_with_deriv(a, b, c, z_start)

	// Subdivide path from z_start -> z into adaptive steps keeping |dz| <= 0.42 * min(|z_cur|, |1 - z_cur|)
	cur := z_start
	for step := 0; step < 32; step += 1 {
		rem := csub(z, cur)
		dist := cabs(rem)
		if dist < 1e-15 do break
		r_sing := r_min(cabs(cur), cabs(csub(c128(1.0), cur)))
		max_step := 0.42 * r_sing
		if dist <= max_step {
			w, dw = hyp2f1_ode_step(a, b, c, cur, z, w, dw)
			break
		}
		// If passing too close to z=1, deflect slightly into upper/lower half-plane
		next := cadd(cur, cscale(rem, max_step / dist))
		d1 := cabs(csub(next, c128(1.0)))
		if d1 < 0.15 {
			perp := C128{-rem.im / dist, rem.re / dist}
			if z.im < 0.0 do perp = cneg(perp)
			next = cadd(cur, cadd(cscale(rem, 0.7 * max_step / dist), cscale(perp, 0.35 * max_step)))
		}
		w, dw = hyp2f1_ode_step(a, b, c, cur, next, w, dw)
		cur = next
	}
	return w
}

hyp2f1 :: proc "contextless" (a, b, c, z: C128) -> C128 {
	if is_p_a, deg_a := is_nonpos_int(a); is_p_a {
		sum := c128(1.0)
		term := c128(1.0)
		for k := 1; k <= deg_a; k += 1 {
			fk := f64(k - 1)
			term = cmul(term, cdiv(cmul(cmul(cadd(a, c128(fk)), cadd(b, c128(fk))), z), cmul(cadd(c, c128(fk)), c128(f64(k)))))
			sum = cadd(sum, term)
		}
		return sum
	}
	if is_p_b, deg_b := is_nonpos_int(b); is_p_b {
		sum := c128(1.0)
		term := c128(1.0)
		for k := 1; k <= deg_b; k += 1 {
			fk := f64(k - 1)
			term = cmul(term, cdiv(cmul(cmul(cadd(a, c128(fk)), cadd(b, c128(fk))), z), cmul(cadd(c, c128(fk)), c128(f64(k)))))
			sum = cadd(sum, term)
		}
		return sum
	}

	az := cabs(z)
	if az <= 0.52 {
		return hyp2f1_series(a, b, c, z)
	}

	// Pfaff transformation w1 = z / (z - 1)
	omz := csub(c128(1.0), z)
	w1 := cdiv(z, csub(z, c128(1.0)))
	if cabs(w1) <= 0.52 {
		pref := cpow(omz, cneg(a))
		return cmul(pref, hyp2f1_series(a, csub(c, b), c, w1))
	}

	// Connection formula w2 = 1 / z (DLMF 15.8.2) when b - a is well away from integers
	inv_z := cdiv(c128(1.0), z)
	if cabs(inv_z) <= 0.52 && dist_to_int(csub(b, a)) > 1e-3 {
		lg_c := clgamma(c)
		lg_a := clgamma(a)
		lg_b := clgamma(b)
		lg_ca := clgamma(csub(c, a))
		lg_cb := clgamma(csub(c, b))
		bma := csub(b, a)
		amb := csub(a, b)
		neg_z := cneg(z)

		pref1 := cexp(csub(cadd(lg_c, clgamma(bma)), cadd(lg_b, lg_ca)))
		pref2 := cexp(csub(cadd(lg_c, clgamma(amb)), cadd(lg_a, lg_cb)))

		t1 := cmul(cmul(pref1, cpow(neg_z, cneg(a))), hyp2f1_series(a, cadd(csub(a, c), c128(1.0)), cadd(csub(a, b), c128(1.0)), inv_z))
		t2 := cmul(cmul(pref2, cpow(neg_z, cneg(b))), hyp2f1_series(b, cadd(csub(b, c), c128(1.0)), cadd(csub(b, a), c128(1.0)), inv_z))
		return cadd(t1, t2)
	}

	// Connection formula w3 = 1 - z (DLMF 15.8.4) when c - a - b is well away from integers
	cab := csub(csub(c, a), b)
	if cabs(omz) <= 0.52 && dist_to_int(cab) > 1e-3 {
		lg_c := clgamma(c)
		pref1 := cexp(csub(cadd(lg_c, clgamma(cab)), cadd(clgamma(csub(c, a)), clgamma(csub(c, b)))))
		pref2 := cexp(csub(cadd(lg_c, clgamma(cneg(cab))), cadd(clgamma(a), clgamma(b))))

		t1 := cmul(pref1, hyp2f1_series(a, b, csub(c128(1.0), cab), omz))
		t2 := cmul(cmul(pref2, cpow(omz, cab)), hyp2f1_series(csub(c, a), csub(c, b), cadd(c128(1.0), cab), omz))
		return cadd(t1, t2)
	}

	// Fallback: ODE Taylor analytic continuation (handles exp(+-i*pi/3) and integer-difference poles)
	return hyp2f1_ode_continue(a, b, c, z)
}
