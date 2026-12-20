package main

g_ws: KrylovSchurWS

fnv1a64 :: #force_inline proc "contextless" (h, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

quantize_f64 :: proc "contextless" (v, scale: f64) -> u64 {
	x := v * scale
	q := i64(x >= 0.0 ? x + 0.5 : x - 0.5)
	return u64(q)
}

zero_A :: proc "contextless" (n: int) {
	for i := 0; i < n*n; i += 1 { g_ws.A[i] = 0.0 }
}

hash_ritz :: proc "contextless" (h_in: u64, k: int) -> u64 {
	// Sort Ritz pairs deterministically by (re, im) before hashing to avoid swap order sensitivity
	re: [MAX_M]f64
	im: [MAX_M]f64
	for i := 0; i < k; i += 1 {
		re[i] = g_ws.ritz_re[i]
		im[i] = g_ws.ritz_im[i]
	}
	for i := 1; i < k; i += 1 {
		kr := re[i]; ki := im[i]
		j := i - 1
		for j >= 0 && (re[j] < kr - 1e-9 || (abs_f64(re[j] - kr) <= 1e-9 && im[j] < ki)) {
			re[j+1] = re[j]; im[j+1] = im[j]
			j -= 1
		}
		re[j+1] = kr; im[j+1] = ki
	}
	h := h_in
	for i := 0; i < k; i += 1 {
		h = fnv1a64(h, quantize_f64(re[i], 1e7))
		h = fnv1a64(h, quantize_f64(im[i], 1e7))
	}
	return h
}

// KAT 1: Non-normal upper-triangular matrix n=24 with known exact eigenvalues 1..24
verify_kat_triangular :: proc "contextless" (h: ^u64) -> bool {
	n := 24
	zero_A(n)
	for i := 0; i < n; i += 1 {
		g_ws.A[i*n+i] = f64(i + 1)
		for j := i + 1; j < n; j += 1 {
			g_ws.A[i*n+j] = 0.35 * sin_f64(0.41 * f64(i + 1) + 0.27 * f64(j + 1)) / f64(j - i)
		}
	}
	// Apply a similarity rotation or solve directly; Krylov-Schur isolates top 6 largest-real: 24,23,22,21,20,19
	res := krylov_schur_solve(&g_ws, n, 14, 6, .LargestReal, 20, 1e-10)
	if !res.converged || res.max_res > 1e-9 {
		return false
	}
	// Verify {24, 23, 22, 21, 20, 19} are all found
	for target := 19; target <= 24; target += 1 {
		found := false
		for i := 0; i < res.k_conv; i += 1 {
			if abs_f64(g_ws.ritz_re[i] - f64(target)) < 1e-7 && abs_f64(g_ws.ritz_im[i]) < 1e-7 {
				found = true
				break
			}
		}
		if !found { return false }
	}
	h^ = hash_ritz(h^, 6)
	return true
}

// KAT 2: Direct Bai-Demmel Schur block swap test (1x1 and 2x2 complex blocks)
verify_kat_schur_swap :: proc "contextless" (h: ^u64) -> bool {
	m := 5
	// Upper quasi-triangular S with blocks: 1x1 (1.0), 2x2 (3 +- 2i), 2x2 (5 +- 1i)
	S_orig := [25]f64{
		1.0,  0.4, -0.3,  0.2,  0.1,
		0.0,  3.0,  2.0,  0.5, -0.2,
		0.0, -2.0,  3.0,  0.3,  0.4,
		0.0,  0.0,  0.0,  5.0,  1.0,
		0.0,  0.0,  0.0, -1.0,  5.0,
	}
	S := S_orig
	Q: [25]f64
	for i := 0; i < m; i += 1 {
		for j := 0; j < m; j += 1 {
			Q[i*m+j] = (i == j) ? 1.0 : 0.0
		}
	}
	k_eff := reorder_schur(m, 4, S[:], Q[:], .LargestReal)
	if k_eff != 4 {
		return false
	}
	// Verify Q^T * S_orig * Q == S and Q^T * Q == I
	for i := 0; i < m; i += 1 {
		for j := 0; j < m; j += 1 {
			qtq: f64 = 0.0
			for p := 0; p < m; p += 1 { qtq += Q[p*m+i] * Q[p*m+j] }
			exp_id := (i == j) ? 1.0 : 0.0
			if abs_f64(qtq - exp_id) > 1e-12 { return false }

			qsq: f64 = 0.0
			for p := 0; p < m; p += 1 {
				for q := 0; q < m; q += 1 {
					qsq += Q[p*m+i] * S_orig[p*m+q] * Q[q*m+j]
				}
			}
			if abs_f64(qsq - S[i*m+j]) > 1e-12 { return false }
		}
	}
	// Reordered diagonal blocks should have Re=5 first, Re=3 second, Re=1 last
	if abs_f64(0.5*(S[0]+S[6]) - 5.0) > 1e-11 { return false }
	if abs_f64(0.5*(S[12]+S[18]) - 3.0) > 1e-11 { return false }
	if abs_f64(S[24] - 1.0) > 1e-11 { return false }
	h^ = fnv1a64(h^, quantize_f64(S[0], 1e8))
	h^ = fnv1a64(h^, quantize_f64(S[12], 1e8))
	h^ = fnv1a64(h^, quantize_f64(S[24], 1e8))
	return true
}

// Return 0 on success, non-zero diagnostic code on failure
run_krylov_schur_suite_code :: proc "contextless" (h: ^u64) -> u64 {
	if !verify_kat_triangular(h) {
		return 0xDEAD7010
	}
	if !verify_kat_schur_swap(h) {
		return 0xDEAD7011
	}

	// Case 1: 2D convection-diffusion nonsymmetric matrix on 8x10 grid (n=80), rightmost eigenvalues
	nx := 8
	ny := 10
	n1 := nx * ny
	zero_A(n1)
	for iy := 0; iy < ny; iy += 1 {
		for ix := 0; ix < nx; ix += 1 {
			row := iy*nx + ix
			g_ws.A[row*n1+row] = -4.0
			if ix > 0      { g_ws.A[row*n1+(row-1)]  = 1.65 }
			if ix + 1 < nx { g_ws.A[row*n1+(row+1)]  = 0.55 }
			if iy > 0      { g_ws.A[row*n1+(row-nx)] = 1.40 }
			if iy + 1 < ny { g_ws.A[row*n1+(row+nx)] = 0.70 }
		}
	}
	r1 := krylov_schur_solve(&g_ws, n1, 24, 6, .LargestReal, 25, 1e-9)
	if !r1.converged || r1.max_res > 1e-8 {
		return 0xDEAD7020 | u64(r1.k_conv)
	}
	h^ = fnv1a64(h^, u64(r1.k_conv))
	h^ = hash_ritz(h^, r1.k_conv)

	// Case 2: Nonsymmetric Tolosa-style / damped advection-coupled matrix (n=72), largest real eigenvalues
	n2 := 72
	zero_A(n2)
	for i := 0; i < n2; i += 1 {
		g_ws.A[i*n2+i] = -1.2 - 0.12 * f64(i)
		if i > 0      { g_ws.A[i*n2+(i-1)] = -1.35 }
		if i + 1 < n2 { g_ws.A[i*n2+(i+1)] = 1.55 }
		if i + 4 < n2 { g_ws.A[i*n2+(i+4)] = 0.35 * sin_f64(0.3 * f64(i + 1)) }
		if i >= 4     { g_ws.A[i*n2+(i-4)] = -0.25 * cos_f64(0.2 * f64(i + 1)) }
	}
	r2 := krylov_schur_solve(&g_ws, n2, 26, 6, .LargestReal, 35, 1e-8)
	if !r2.converged || r2.max_res > 1e-7 {
		return 0xDEAD7030 | u64(r2.k_conv)
	}
	h^ = fnv1a64(h^, u64(r2.k_conv))
	h^ = hash_ritz(h^, r2.k_conv)

	// Case 3: Nonsymmetric coupled oscillator / fluid stability matrix (n=90), largest magnitude eigenvalues
	n3 := 90
	zero_A(n3)
	for i := 0; i < n3; i += 1 {
		g_ws.A[i*n3+i] = -0.25 - 0.08 * f64(i)
		if i > 0      { g_ws.A[i*n3+(i-1)] = -1.45 }
		if i + 1 < n3 { g_ws.A[i*n3+(i+1)] = 1.25 }
		if i + 2 < n3 { g_ws.A[i*n3+(i+2)] = -0.35 }
		if i >= 2     { g_ws.A[i*n3+(i-2)] = 0.25 }
	}
	r3 := krylov_schur_solve(&g_ws, n3, 26, 8, .LargestMag, 30, 1e-8)
	if !r3.converged || r3.max_res > 1e-7 {
		return 0xDEAD7040 | u64(r3.k_conv)
	}
	h^ = fnv1a64(h^, u64(r3.k_conv))
	h^ = hash_ritz(h^, r3.k_conv)

	return 0
}
