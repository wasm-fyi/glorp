package main

MAX_SECRET_LEN :: 256
MAX_SHARES :: 32
MAX_THRESHOLD :: 16

Share :: struct {
	x: u8,
	y: [MAX_SECRET_LEN]u8,
}

splitmix64 :: #force_inline proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

// Build k x n Vandermonde matrix V[i][j] = x_i^j in GF(2^8).
build_vandermonde :: proc "contextless" (
	tbl: ^GF256_Tables,
	xs: []u8,
	k: int,
	n: int,
	vmat: ^[MAX_SHARES][MAX_THRESHOLD]u8,
) {
	for i in 0 ..< n {
		p: u8 = 1
		xi := xs[i]
		for j in 0 ..< k {
			vmat[i][j] = p
			p = gf_mul(tbl, p, xi)
		}
	}
}

// Evaluate f(x) = sum_{j=0}^{k-1} coeffs[j] * x^j via Horner's method.
eval_poly_horner :: proc "contextless" (
	tbl: ^GF256_Tables,
	coeffs: []u8,
	k: int,
	x: u8,
) -> u8 {
	acc: u8 = 0
	for j := k - 1; j >= 0; j -= 1 {
		acc = gf_add(gf_mul(tbl, acc, x), coeffs[j])
	}
	return acc
}

// Split a secret into n shares with reconstruction threshold k over GF(2^8).
shamir_split :: proc "contextless" (
	tbl: ^GF256_Tables,
	secret: []u8,
	k: int,
	n: int,
	seed: u64,
	shares: []Share,
) -> bool {
	if k < 2 || k > n || n > MAX_SHARES || k > MAX_THRESHOLD || len(secret) > MAX_SECRET_LEN {
		return false
	}

	xs: [MAX_SHARES]u8
	for i in 0 ..< n {
		xs[i] = u8(i + 1)
		shares[i].x = xs[i]
	}

	vmat: [MAX_SHARES][MAX_THRESHOLD]u8
	build_vandermonde(tbl, xs[:], k, n, &vmat)

	rng := seed
	coeffs: [MAX_THRESHOLD]u8
	w: u64 = 0
	avail := 0

	for b in 0 ..< len(secret) {
		coeffs[0] = secret[b]
		for j in 1 ..< k {
			if avail == 0 {
				w = splitmix64(&rng)
				avail = 8
			}
			coeffs[j] = u8(w & 0xff)
			w >>= 8
			avail -= 1
		}

		for i in 0 ..< n {
			acc: u8 = 0
			for j in 0 ..< k {
				acc ~= gf_mul(tbl, vmat[i][j], coeffs[j])
			}
			shares[i].y[b] = acc
		}

		// Cross-check first share against Horner evaluation
		if shares[0].y[b] != eval_poly_horner(tbl, coeffs[:], k, shares[0].x) {
			return false
		}
	}
	return true
}

// Recover secret from exactly k distinct shares using Lagrange interpolation at x = 0.
shamir_recover :: proc "contextless" (
	tbl: ^GF256_Tables,
	subset: []Share,
	k: int,
	secret_len: int,
	out: []u8,
) -> bool {
	if k < 2 || k > MAX_THRESHOLD || len(subset) < k || secret_len > MAX_SECRET_LEN {
		return false
	}

	// Precompute Lagrange basis coefficients L_i(0) = prod_{j != i} x_j / (x_j ^ x_i).
	lagrange: [MAX_THRESHOLD]u8
	for i in 0 ..< k {
		num: u8 = 1
		den: u8 = 1
		xi := subset[i].x
		if xi == 0 {
			return false
		}
		for j in 0 ..< k {
			if i == j {
				continue
			}
			xj := subset[j].x
			if xj == xi {
				return false
			}
			num = gf_mul(tbl, num, xj)
			den = gf_mul(tbl, den, gf_add(xj, xi))
		}
		lagrange[i] = gf_div(tbl, num, den)
	}

	for b in 0 ..< secret_len {
		acc: u8 = 0
		for i in 0 ..< k {
			acc ~= gf_mul(tbl, subset[i].y[b], lagrange[i])
		}
		out[b] = acc
	}
	return true
}

// Proactive share refresh: add a zero-constant-term random (k-1)-degree polynomial delta(x)
// so each share changes while f'(0) = f(0) remains unchanged.
shamir_refresh :: proc "contextless" (
	tbl: ^GF256_Tables,
	shares: []Share,
	k: int,
	n: int,
	secret_len: int,
	seed: u64,
) {
	rng := seed
	coeffs: [MAX_THRESHOLD]u8
	coeffs[0] = 0
	for b in 0 ..< secret_len {
		for j in 1 ..< k {
			coeffs[j] = u8(splitmix64(&rng) & 0xff)
		}
		for i in 0 ..< n {
			delta := eval_poly_horner(tbl, coeffs[:], k, shares[i].x)
			shares[i].y[b] ~= delta
		}
	}
}
