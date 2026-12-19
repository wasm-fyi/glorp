package main

MLKEM768_INDCPA_PUBLICKEYBYTES :: KYBER_K * 384 + 32 // 1184
MLKEM768_INDCPA_SECRETKEYBYTES :: KYBER_K * 384      // 1152
MLKEM768_PUBLICKEYBYTES :: MLKEM768_INDCPA_PUBLICKEYBYTES // 1184
MLKEM768_SECRETKEYBYTES :: MLKEM768_INDCPA_SECRETKEYBYTES + MLKEM768_PUBLICKEYBYTES + 64 // 2400
MLKEM768_CIPHERTEXTBYTES :: KYBER_K * 320 + 128 // 1088
MLKEM768_SSBYTES :: 32

MlKemWorkspace :: struct {
	mat:  [KYBER_K]PolyVec,
	s:    PolyVec,
	e:    PolyVec,
	pkpv: PolyVec,
	sp:   PolyVec,
	ep:   PolyVec,
	b:    PolyVec,
	v:    Poly,
	k:    Poly,
	epp:  Poly,
	mp:   Poly,
	cmp:  [MLKEM768_CIPHERTEXTBYTES]u8,
}

ct_verify :: proc "contextless" (a: []u8, b: []u8) -> u8 {
	r: u8 = 0
	for i := 0; i < len(a); i += 1 {
		r |= a[i] ~ b[i]
	}
	return u8((u32(0) - u32(r)) >> 31)
}

ct_cmov :: proc "contextless" (dst: []u8, src: []u8, cond: u8) {
	mask := u8(0) - cond
	for i := 0; i < len(dst); i += 1 {
		dst[i] ~= mask & (src[i] ~ dst[i])
	}
}

indcpa_keypair_derand :: proc "contextless" (ws: ^MlKemWorkspace, pk: []u8, sk: []u8, coins: []u8) {
	inbuf: [33]u8
	buf: [64]u8
	for i := 0; i < 32; i += 1 {
		inbuf[i] = coins[i]
	}
	inbuf[32] = KYBER_K
	sha3_512(buf[:], inbuf[:])
	publicseed := buf[:32]
	noiseseed := buf[32:64]

	gen_matrix(&ws.mat, publicseed, false)

	nonce: u8 = 0
	for i := 0; i < KYBER_K; i += 1 {
		poly_getnoise_eta(&ws.s.vec[i], noiseseed, nonce)
		nonce += 1
	}
	for i := 0; i < KYBER_K; i += 1 {
		poly_getnoise_eta(&ws.e.vec[i], noiseseed, nonce)
		nonce += 1
	}

	polyvec_ntt(&ws.s)
	polyvec_ntt(&ws.e)

	for i := 0; i < KYBER_K; i += 1 {
		polyvec_basemul_acc_montgomery(&ws.pkpv.vec[i], &ws.mat[i], &ws.s)
		poly_tomont(&ws.pkpv.vec[i])
	}
	polyvec_add(&ws.pkpv, &ws.pkpv, &ws.e)
	polyvec_reduce(&ws.pkpv)

	polyvec_tobytes(sk[:MLKEM768_INDCPA_SECRETKEYBYTES], &ws.s)
	polyvec_tobytes(pk[:KYBER_K * 384], &ws.pkpv)
	for i := 0; i < 32; i += 1 {
		pk[KYBER_K * 384 + i] = publicseed[i]
	}
}

indcpa_enc :: proc "contextless" (ws: ^MlKemWorkspace, ct: []u8, msg: []u8, pk: []u8, coins: []u8) -> bool {
	if !polyvec_frombytes(&ws.pkpv, pk[:KYBER_K * 384]) {
		return false
	}
	seed := pk[KYBER_K * 384 : KYBER_K * 384 + 32]
	poly_frommsg(&ws.k, msg)
	gen_matrix(&ws.mat, seed, true)

	nonce: u8 = 0
	for i := 0; i < KYBER_K; i += 1 {
		poly_getnoise_eta(&ws.sp.vec[i], coins, nonce)
		nonce += 1
	}
	for i := 0; i < KYBER_K; i += 1 {
		poly_getnoise_eta(&ws.ep.vec[i], coins, nonce)
		nonce += 1
	}
	poly_getnoise_eta(&ws.epp, coins, nonce)

	polyvec_ntt(&ws.sp)
	for i := 0; i < KYBER_K; i += 1 {
		polyvec_basemul_acc_montgomery(&ws.b.vec[i], &ws.mat[i], &ws.sp)
	}
	polyvec_basemul_acc_montgomery(&ws.v, &ws.pkpv, &ws.sp)

	polyvec_invntt_tomont(&ws.b)
	poly_invntt_tomont(&ws.v)

	polyvec_add(&ws.b, &ws.b, &ws.ep)
	poly_add(&ws.v, &ws.v, &ws.epp)
	poly_add(&ws.v, &ws.v, &ws.k)
	polyvec_reduce(&ws.b)
	poly_reduce(&ws.v)

	polyvec_compress(ct[:KYBER_K * 320], &ws.b)
	poly_compress(ct[KYBER_K * 320 : MLKEM768_CIPHERTEXTBYTES], &ws.v)
	return true
}

indcpa_dec :: proc "contextless" (ws: ^MlKemWorkspace, msg: []u8, ct: []u8, sk: []u8) {
	polyvec_decompress(&ws.b, ct[:KYBER_K * 320])
	poly_decompress(&ws.v, ct[KYBER_K * 320 : MLKEM768_CIPHERTEXTBYTES])
	polyvec_frombytes(&ws.s, sk[:MLKEM768_INDCPA_SECRETKEYBYTES])

	polyvec_ntt(&ws.b)
	polyvec_basemul_acc_montgomery(&ws.mp, &ws.s, &ws.b)
	poly_invntt_tomont(&ws.mp)

	poly_sub(&ws.mp, &ws.v, &ws.mp)
	poly_reduce(&ws.mp)
	poly_tomsg(msg, &ws.mp)
}

// FIPS 203 ML-KEM-768 KeyGen_internal(d, z)
mlkem768_keygen_derand :: proc "contextless" (ws: ^MlKemWorkspace, ek: []u8, dk: []u8, d: []u8, z: []u8) {
	indcpa_keypair_derand(ws, ek, dk[:MLKEM768_INDCPA_SECRETKEYBYTES], d)
	off := MLKEM768_INDCPA_SECRETKEYBYTES
	for i := 0; i < MLKEM768_PUBLICKEYBYTES; i += 1 {
		dk[off + i] = ek[i]
	}
	off += MLKEM768_PUBLICKEYBYTES
	sha3_256(dk[off : off + 32], ek[:MLKEM768_PUBLICKEYBYTES])
	off += 32
	for i := 0; i < 32; i += 1 {
		dk[off + i] = z[i]
	}
}

// FIPS 203 ML-KEM-768 Encaps_internal(ek, m)
mlkem768_encaps_derand :: proc "contextless" (ws: ^MlKemWorkspace, ct: []u8, ss: []u8, ek: []u8, m: []u8) -> bool {
	buf: [64]u8
	kr: [64]u8
	for i := 0; i < 32; i += 1 {
		buf[i] = m[i]
	}
	sha3_256(buf[32:64], ek[:MLKEM768_PUBLICKEYBYTES])
	sha3_512(kr[:], buf[:])
	if !indcpa_enc(ws, ct, buf[:32], ek, kr[32:64]) {
		return false
	}
	for i := 0; i < 32; i += 1 {
		ss[i] = kr[i]
	}
	return true
}

// FIPS 203 ML-KEM-768 Decaps_internal(dk, ct) with constant-time implicit rejection
mlkem768_decaps :: proc "contextless" (ws: ^MlKemWorkspace, ss: []u8, ct: []u8, dk: []u8) {
	buf: [64]u8
	kr: [64]u8
	rej_in: [32 + MLKEM768_CIPHERTEXTBYTES]u8
	k_bar: [32]u8

	ek := dk[MLKEM768_INDCPA_SECRETKEYBYTES : MLKEM768_INDCPA_SECRETKEYBYTES + MLKEM768_PUBLICKEYBYTES]
	hek_off := MLKEM768_INDCPA_SECRETKEYBYTES + MLKEM768_PUBLICKEYBYTES
	z_off := hek_off + 32

	indcpa_dec(ws, buf[:32], ct, dk[:MLKEM768_INDCPA_SECRETKEYBYTES])
	for i := 0; i < 32; i += 1 {
		buf[32 + i] = dk[hek_off + i]
	}
	sha3_512(kr[:], buf[:])

	indcpa_enc(ws, ws.cmp[:], buf[:32], ek, kr[32:64])
	fail := ct_verify(ct[:MLKEM768_CIPHERTEXTBYTES], ws.cmp[:])

	for i := 0; i < 32; i += 1 {
		rej_in[i] = dk[z_off + i]
	}
	for i := 0; i < MLKEM768_CIPHERTEXTBYTES; i += 1 {
		rej_in[32 + i] = ct[i]
	}
	shake256(k_bar[:], rej_in[:])

	for i := 0; i < 32; i += 1 {
		ss[i] = kr[i]
	}
	ct_cmov(ss[:32], k_bar[:], fail)
}
