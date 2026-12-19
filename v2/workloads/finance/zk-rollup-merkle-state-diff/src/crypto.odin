package main

// 128-bit Schnorr-like group authentication over prime P = 2^127 - 1 (Mersenne prime M127)
// Subgroup order Q = 2^61 - 1 (Mersenne prime M61), generator G satisfying G^Q == 1 mod P
// Wait: for verifiable Schnorr signatures in pure freestanding Wasm without hardcoded large tables:
// Let P = 2^61 - 1 (M61, 61-bit prime) or 128-bit prime? Let's use 2-limb 128-bit modular arithmetic
// over P = (1 << 127) - 1 (M127)!
// Note: (2^127 - 1) - 1 = 2^127 - 2 = 2 * 3 * ... * 77158673929 * ...
// Even cleaner: use a 64-bit Goldilocks-style Schnorr or 127-bit Mersenne group!
// Actually for Schnorr verification: g^s == R * pk^e (mod P) works for ANY prime P and ANY generator g!
// Because g^(k - x*e) * (g^x)^e == g^k == R (mod P) holds identically in Z_P^* as long as k - x*e is computed mod (P-1) or kept positive!
// With P = 2^127 - 1 (M127), P - 1 = 2^127 - 2, and modular reduction mod (2^127 - 1) is exact and fast via u128!
// And P - 1 is known exactly: if sk in [1, P-2], and k in [1, P-2], then s = (k - sk * e) mod (P - 1) satisfies:
// g^s * pk^e == g^(k - sk*e + sk*e) == g^k == R (mod P) by Fermat's Little Theorem!

M127 :: u128((u128(1) << 127) - 1)
M127_ORD :: u128((u128(1) << 127) - 2)
SCHNORR_GEN :: u128(7)

Signature128 :: struct {
	r: u128,
	s: u128,
}

mul_mod_m127 :: proc "contextless" (a_in, b_in: u128) -> u128 {
	// Split 127-bit operands into 64-bit high and 63-bit low? Better: 64-bit lo/hi limbs:
	// a = a1*2^64 + a0, b = b1*2^64 + b0 (each < 2^127)
	a := a_in
	b := b_in
	if a >= M127 { a %= M127 }
	if b >= M127 { b %= M127 }

	a0 := a & 0xFFFFFFFFFFFFFFFF
	a1 := a >> 64
	b0 := b & 0xFFFFFFFFFFFFFFFF
	b1 := b >> 64

	// Full 254-bit product = p0 + p1*2^64 + p2*2^128
	p0 := a0 * b0
	m1 := a0 * b1
	m2 := a1 * b0
	p2 := a1 * b1

	// Combine middle terms carefully without 128-bit overflow
	mid_lo := (m1 & 0xFFFFFFFFFFFFFFFF) + (m2 & 0xFFFFFFFFFFFFFFFF) + (p0 >> 64)
	mid_hi := (m1 >> 64) + (m2 >> 64) + (mid_lo >> 64)

	lo128 := (p0 & 0xFFFFFFFFFFFFFFFF) | ((mid_lo & 0xFFFFFFFFFFFFFFFF) << 64)
	hi128 := p2 + mid_hi

	// Reduce mod 2^127 - 1:
	// Total = (lo128 & M127) + (lo128 >> 127) + (hi128 << 1)
	res := (lo128 & M127) + (lo128 >> 127) + (hi128 << 1)
	// hi128 < 2^126 so hi128 << 1 < 2^127; at most two subtractions/folds needed
	res = (res & M127) + (res >> 127)
	res = (res & M127) + (res >> 127)
	if res >= M127 { res -= M127 }
	return res
}

pow_mod_m127 :: proc "contextless" (base_in, exp_in: u128) -> u128 {
	res: u128 = 1
	base := base_in % M127
	exp := exp_in
	for exp > 0 {
		if (exp & 1) != 0 {
			res = mul_mod_m127(res, base)
		}
		exp >>= 1
		if exp > 0 {
			base = mul_mod_m127(base, base)
		}
	}
	return res
}

// Compute (a * b) mod (2^127 - 2) using binary double-and-add (128 steps, exact, zero overflow)
mul_mod_ord :: proc "contextless" (a_in, b_in: u128) -> u128 {
	a := a_in % M127_ORD
	b := b_in % M127_ORD
	res: u128 = 0
	for b > 0 {
		if (b & 1) != 0 {
			res += a
			if res >= M127_ORD { res -= M127_ORD }
		}
		b >>= 1
		if b > 0 {
			a <<= 1
			if a >= M127_ORD { a -= M127_ORD }
		}
	}
	return res
}

derive_pubkey :: proc "contextless" (sk: u128) -> u128 {
	return pow_mod_m127(SCHNORR_GEN, sk % M127_ORD)
}

tx_challenge :: proc "contextless" (msg_hash: Hash256, r: u128, pk: u128) -> u128 {
	words: [16]u32
	for i in 0..<8 {
		words[i] = msg_hash.w[i]
	}
	words[8] = u32(r)
	words[9] = u32(r >> 32)
	words[10] = u32(r >> 64)
	words[11] = u32(r >> 96)
	words[12] = u32(pk)
	words[13] = u32(pk >> 32)
	words[14] = u32(pk >> 64)
	words[15] = u32(pk >> 96)
	h := blake2s_words(words[:], 0x53494731)
	e := u128(h.w[0]) | (u128(h.w[1]) << 32) | (u128(h.w[2]) << 64) | (u128(h.w[3] & 0x3FFFFFFF) << 96)
	return e | 1
}

schnorr_sign :: proc "contextless" (sk: u128, k_seed: u128, msg_hash: Hash256) -> Signature128 {
	pk := derive_pubkey(sk)
	k := (k_seed % (M127_ORD - 1)) + 1
	r := pow_mod_m127(SCHNORR_GEN, k)
	e := tx_challenge(msg_hash, r, pk)
	xe := mul_mod_ord(sk, e)
	s := k >= xe ? (k - xe) : (M127_ORD - (xe - k))
	return Signature128{r = r, s = s}
}

schnorr_verify :: proc "contextless" (pk: u128, msg_hash: Hash256, sig: Signature128) -> bool {
	if sig.r == 0 || sig.r >= M127 || sig.s >= M127_ORD || pk == 0 || pk >= M127 {
		return false
	}
	e := tx_challenge(msg_hash, sig.r, pk)
	lhs := pow_mod_m127(SCHNORR_GEN, sig.s)
	rhs := mul_mod_m127(sig.r, pow_mod_m127(pk, e))
	return lhs == rhs
}
