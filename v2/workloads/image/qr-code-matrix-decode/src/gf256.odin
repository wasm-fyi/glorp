package main

GF256 :: struct {
	exp: [512]u8,
	log: [256]u8,
}

gf256_init :: proc "contextless" (gf: ^GF256) {
	// Primitive polynomial x^8 + x^4 + x^3 + x^2 + 1 (0x11D)
	x: u32 = 1
	for i in 0..<255 {
		gf.exp[i] = u8(x)
		gf.log[x] = u8(i)
		x <<= 1
		if (x & 0x100) != 0 {
			x ~= 0x11D
		}
	}
	gf.log[0] = 0
	for i in 255..<512 {
		gf.exp[i] = gf.exp[i - 255]
	}
}

gf_mul :: proc "contextless" (gf: ^GF256, a, b: u8) -> u8 {
	if a == 0 || b == 0 { return 0 }
	return gf.exp[int(gf.log[a]) + int(gf.log[b])]
}

gf_div :: proc "contextless" (gf: ^GF256, a, b: u8) -> u8 {
	if a == 0 { return 0 }
	if b == 0 { return 0 }
	diff := int(gf.log[a]) - int(gf.log[b])
	if diff < 0 { diff += 255 }
	return gf.exp[diff]
}

gf_inv :: proc "contextless" (gf: ^GF256, a: u8) -> u8 {
	if a == 0 { return 0 }
	return gf.exp[255 - int(gf.log[a])]
}

gf_pow_alpha :: proc "contextless" (gf: ^GF256, p: int) -> u8 {
	m := p % 255
	if m < 0 { m += 255 }
	return gf.exp[m]
}

// Evaluates polynomial c[0] + c[1]*x + ... + c[deg]*x^deg in GF(256)
gf_poly_eval :: proc "contextless" (gf: ^GF256, c: []u8, x: u8) -> u8 {
	if len(c) == 0 { return 0 }
	acc: u8 = 0
	for i := len(c) - 1; i >= 0; i -= 1 {
		acc = gf_mul(gf, acc, x) ~ c[i]
	}
	return acc
}

// Encodes data[0..data_len-1] into out_cw[0..data_len+ec_len-1] with RS parity.
rs_encode_block :: proc "contextless" (gf: ^GF256, data: []u8, ec_len: int, out_cw: []u8) {
	data_len := len(data)
	// Build generator polynomial G(x) = prod_{i=0}^{ec_len-1} (x - alpha^i)
	// Stored low-to-high: g[0]..g[ec_len]
	g: [32]u8
	g[0] = 1
	for i in 1..=ec_len { g[i] = 0 }

	for i in 0..<ec_len {
		root := gf.exp[i]
		for j := i + 1; j >= 1; j -= 1 {
			g[j] = g[j - 1] ~ gf_mul(gf, g[j], root)
		}
		g[0] = gf_mul(gf, g[0], root)
	}

	// Copy message and compute remainder of data(x) * x^ec_len mod G(x)
	rem: [32]u8
	for i in 0..<ec_len { rem[i] = 0 }

	for i in 0..<data_len {
		out_cw[i] = data[i]
		factor := data[i] ~ rem[ec_len - 1]
		for j := ec_len - 1; j >= 1; j -= 1 {
			rem[j] = rem[j - 1] ~ gf_mul(gf, g[j], factor)
		}
		rem[0] = gf_mul(gf, g[0], factor)
	}

	for i in 0..<ec_len {
		out_cw[data_len + i] = rem[ec_len - 1 - i]
	}
}

// Berlekamp-Massey + Chien Search + Forney Error Correction in GF(256).
// Returns (corrected_count, ok).
rs_decode_block :: proc "contextless" (gf: ^GF256, cw: []u8, ec_len: int) -> (int, bool) {
	n := len(cw)
	if ec_len <= 0 || ec_len > 30 || n <= ec_len { return 0, false }

	// 1. Compute syndromes S_j = cw(alpha^j) for j = 0..ec_len-1
	syn: [32]u8
	has_err := false
	for j in 0..<ec_len {
		root := gf.exp[j]
		s: u8 = 0
		for i in 0..<n {
			s = gf_mul(gf, s, root) ~ cw[i]
		}
		syn[j] = s
		if s != 0 { has_err = true }
	}
	if !has_err { return 0, true }

	// 2. Berlekamp-Massey to find error-locator Lambda(x)
	C: [32]u8 // current Lambda
	B: [32]u8 // previous Lambda
	T: [32]u8
	for i in 0..<32 { C[i] = 0; B[i] = 0; T[i] = 0 }
	C[0] = 1
	B[0] = 1
	L := 0
	m := 1
	b: u8 = 1

	for k in 0..<ec_len {
		d := syn[k]
		for i in 1..=L {
			d ~= gf_mul(gf, C[i], syn[k - i])
		}
		if d == 0 {
			m += 1
		} else {
			for i in 0..=ec_len { T[i] = C[i] }
			coeff := gf_div(gf, d, b)
			for i := 0; i + m <= ec_len; i += 1 {
				C[i + m] ~= gf_mul(gf, coeff, B[i])
			}
			if 2 * L <= k {
				L = k + 1 - L
				for i in 0..=ec_len { B[i] = T[i] }
				b = d
				m = 1
			} else {
				m += 1
			}
		}
	}

	if L == 0 || L > ec_len / 2 {
		return 0, false
	}

	// 3. Chien Search: find error positions p where Lambda(alpha^{-p}) == 0
	err_pos: [16]int
	err_x: [16]u8
	err_xinv: [16]u8
	found := 0

	for idx in 0..<n {
		power := n - 1 - idx
		x := gf_pow_alpha(gf, power)
		xinv := gf_inv(gf, x)
		if gf_poly_eval(gf, C[:L+1], xinv) == 0 {
			if found >= 16 { return 0, false }
			err_pos[found] = idx
			err_x[found] = x
			err_xinv[found] = xinv
			found += 1
		}
	}

	if found != L {
		return 0, false
	}

	// 4. Error Evaluator Omega(x) = (S(x) * Lambda(x)) mod x^ec_len
	omega: [32]u8
	for i in 0..<ec_len {
		acc: u8 = 0
		for j in 0..=min(i, L) {
			acc ~= gf_mul(gf, syn[i - j], C[j])
		}
		omega[i] = acc
	}

	// Formal derivative Lambda'(x) in GF(2^m): odd-index terms become even
	lambda_prime: [32]u8
	for i in 0..<L {
		if (i & 1) == 0 {
			lambda_prime[i] = C[i + 1]
		} else {
			lambda_prime[i] = 0
		}
	}

	// 5. Forney formula: e_k = X_k * Omega(X_k^{-1}) / Lambda'(X_k^{-1})
	for k in 0..<found {
		xinv := err_xinv[k]
		num := gf_mul(gf, err_x[k], gf_poly_eval(gf, omega[:ec_len], xinv))
		den := gf_poly_eval(gf, lambda_prime[:L], xinv)
		if den == 0 { return 0, false }
		mag := gf_div(gf, num, den)
		cw[err_pos[k]] ~= mag
	}

	// 6. Re-verify all syndromes are zero after error repair
	for j in 0..<ec_len {
		root := gf.exp[j]
		s: u8 = 0
		for i in 0..<n {
			s = gf_mul(gf, s, root) ~ cw[i]
		}
		if s != 0 { return 0, false }
	}

	return found, true
}
