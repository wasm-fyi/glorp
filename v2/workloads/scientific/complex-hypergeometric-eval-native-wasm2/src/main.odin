package main

fnv_mix_u64 :: proc "contextless" (h_in, v: u64) -> u64 {
	h := h_in ~ v
	h *= 0x100000001b3
	h ~= h >> 33
	h *= 0xff51afd7ed558ccd
	h ~= h >> 33
	return h
}

fnv_mix_c128 :: proc "contextless" (h: u64, z: C128) -> u64 {
	// Quantize at 1e8 so tiny transcendental differences remain exact across IEEE-754 engines
	qr := i64(z.re * 1e8 + (z.re >= 0.0 ? 0.5 : -0.5))
	qi := i64(z.im * 1e8 + (z.im >= 0.0 ? 0.5 : -0.5))
	res := fnv_mix_u64(h, transmute(u64)qr)
	return fnv_mix_u64(res, transmute(u64)qi)
}

verify_identities :: proc "contextless" () -> bool {
	// 1. 2F1(1, 1; 2; z) = -log(1 - z) / z across unit disk, Re<0, |z|>1, corner exp(i*pi/3)
	test_z := [5]C128{
		C128{0.35, -0.25},
		C128{-1.4, 0.7},
		C128{0.5, 0.8660254037844386}, // exp(i*pi/3)
		C128{0.85, 0.25},
		C128{-2.5, -1.8},
	}
	for i := 0; i < 5; i += 1 {
		z := test_z[i]
		lhs := hyp2f1(c128(1.0), c128(1.0), c128(2.0), z)
		rhs := cdiv(cneg(clog(csub(c128(1.0), z))), z)
		if cabs(csub(lhs, rhs)) > 1e-10 * r_max(1.0, cabs(rhs)) {
			return false
		}
	}

	// 2. Euler transformation: 2F1(a, b; c; z) == (1 - z)^(c - a - b) * 2F1(c - a, c - b; c; z)
	a := C128{0.6, 0.35}
	b := C128{1.2, -0.45}
	c := C128{2.4, 0.2}
	z_eu := C128{-0.8, 0.9}
	f_eu1 := hyp2f1(a, b, c, z_eu)
	f_eu2 := cmul(cpow(csub(c128(1.0), z_eu), csub(csub(c, a), b)), hyp2f1(csub(c, a), csub(c, b), c, z_eu))
	if cabs(csub(f_eu1, f_eu2)) > 1e-10 * cabs(f_eu1) {
		return false
	}

	// 3. Kummer transformation & closed forms for 1F1:
	//    1F1(a, a, z) == exp(z)
	z_k := C128{-3.5, 2.2}
	if cabs(csub(hyp1f1(C128{1.7, -0.4}, C128{1.7, -0.4}, z_k), cexp(z_k))) > 1e-10 {
		return false
	}
	//    1F1(1, 2, z) == (exp(z) - 1) / z
	z_k2 := C128{1.4, -1.9}
	rhs_k2 := cdiv(csub(cexp(z_k2), c128(1.0)), z_k2)
	if cabs(csub(hyp1f1(c128(1.0), c128(2.0), z_k2), rhs_k2)) > 1e-10 * cabs(rhs_k2) {
		return false
	}
	//    1F1(a, b, z) == exp(z) * 1F1(b - a, b, -z) at large |z|
	z_as := C128{-18.0, 28.0}
	k_lhs := hyp1f1(a, c, z_as)
	k_rhs := cmul(cexp(z_as), hyp1f1(csub(c, a), c, cneg(z_as)))
	if cabs(csub(k_lhs, k_rhs)) > 1e-7 * r_max(1.0, cabs(k_lhs)) {
		return false
	}

	return true
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	if !verify_identities() {
		return 0xDEAD0001
	}

	h: u64 = 0xcbf29ce484222325

	// Sweep Gauss 2F1 across all regions of C
	params_a := [4]C128{{0.5, 0.25}, {1.3, -0.4}, {-0.75, 0.6}, {2.1, 0.85}}
	params_b := [4]C128{{0.75, -0.3}, {2.2, 0.5}, {1.15, -0.2}, {0.4, -0.9}}
	params_c := [4]C128{{1.8, 0.1}, {3.1, -0.35}, {2.5, 0.45}, {3.6, -0.15}}

	z_grid := [12]C128{
		{0.3, 0.2},         // inside |z| <= 0.52
		{-0.4, -0.25},      // inside |z| <= 0.52
		{-1.2, 0.6},        // Pfaff z/(z-1)
		{-3.5, -1.8},       // Pfaff + 1/z
		{0.5, 0.8660254},   // corner exp(i*pi/3)
		{0.5, -0.8660254},  // corner exp(-i*pi/3)
		{0.82, 0.22},       // near z=1 (1-z)
		{0.92, -0.15},      // near z=1 (1-z)
		{2.4, 1.3},         // |z| > 2 upper half-plane
		{-2.8, 2.1},        // |z| > 2 left half-plane
		{0.1, 1.6},         // imaginary axis |z| > 1
		{1.3, 0.9},         // intermediate right half-plane
	}

	for p := 0; p < 4; p += 1 {
		for zi := 0; zi < 12; zi += 1 {
			val := hyp2f1(params_a[p], params_b[p], params_c[p], z_grid[zi])
			h = fnv_mix_c128(h, val)
		}
	}

	// Sweep confluent 1F1 across moderate and asymptotic regimes
	z_confluent := [10]C128{
		{0.5, 0.4},
		{-1.5, 2.1},
		{4.2, -3.1},
		{-8.5, -4.0},
		{12.0, 7.5},
		{-14.0, 9.0},
		{24.0, -18.0},
		{-26.0, 22.0},
		{35.0, 12.0},
		{-36.0, -15.0},
	}

	for p := 0; p < 4; p += 1 {
		for zi := 0; zi < 10; zi += 1 {
			val := hyp1f1(params_a[p], params_c[p], z_confluent[zi])
			// Scale by 1/(1 + |val|) when magnitude is huge to keep FNV quantization finite
			mag := cabs(val)
			norm_val := mag > 1e6 ? cscale(val, 1.0 / mag) : val
			h = fnv_mix_c128(h, norm_val)
		}
	}

	return h
}
