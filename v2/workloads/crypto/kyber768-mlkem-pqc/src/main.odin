package main

g_ws: MlKemWorkspace
g_ek: [MLKEM768_PUBLICKEYBYTES]u8
g_dk: [MLKEM768_SECRETKEYBYTES]u8
g_ct: [MLKEM768_CIPHERTEXTBYTES]u8
g_ss_enc: [MLKEM768_SSBYTES]u8
g_ss_dec: [MLKEM768_SSBYTES]u8
g_ss_rej: [MLKEM768_SSBYTES]u8

fnv1a64_bytes :: proc "contextless" (h: u64, data: []u8) -> u64 {
	acc := h
	for i := 0; i < len(data); i += 1 {
		acc ~= u64(data[i])
		acc *= 1099511628211
	}
	return acc
}

KemStageFn :: proc "contextless" (round: u32, h: u64) -> (u64, bool)

stage_keygen :: proc "contextless" (round: u32, h: u64) -> (u64, bool) {
	d: [32]u8
	z: [32]u8
	for i := 0; i < 32; i += 1 {
		d[i] = u8((round * 67 + u32(i) * 19 + 0x3C) & 0xFF)
		z[i] = u8((round * 101 + u32(i) * 31 + 0x91) & 0xFF)
	}
	mlkem768_keygen_derand(&g_ws, g_ek[:], g_dk[:], d[:], z[:])
	return fnv1a64_bytes(h, g_ek[:]), true
}

stage_encaps :: proc "contextless" (round: u32, h: u64) -> (u64, bool) {
	m: [32]u8
	for i := 0; i < 32; i += 1 {
		m[i] = u8((round * 43 + u32(i) * 23 + 0x7E) & 0xFF)
	}
	if !mlkem768_encaps_derand(&g_ws, g_ct[:], g_ss_enc[:], g_ek[:], m[:]) {
		return 0xDEAD0100, false
	}
	return fnv1a64_bytes(h, g_ct[:]), true
}

stage_decaps_and_reject :: proc "contextless" (round: u32, h: u64) -> (u64, bool) {
	mlkem768_decaps(&g_ws, g_ss_dec[:], g_ct[:], g_dk[:])
	// Exact shared secret equality check
	for i := 0; i < MLKEM768_SSBYTES; i += 1 {
		if g_ss_enc[i] != g_ss_dec[i] {
			return 0xDEAD0200 + u64(round), false
		}
	}
	acc := fnv1a64_bytes(h, g_ss_dec[:])

	// Tamper ciphertext and verify FIPS 203 implicit rejection yields distinct deterministic key
	tamper_pos := int((round * 97 + 13) % MLKEM768_CIPHERTEXTBYTES)
	g_ct[tamper_pos] ~= 0x04
	mlkem768_decaps(&g_ws, g_ss_rej[:], g_ct[:], g_dk[:])
	g_ct[tamper_pos] ~= 0x04

	same := true
	for i := 0; i < MLKEM768_SSBYTES; i += 1 {
		if g_ss_rej[i] != g_ss_enc[i] {
			same = false
			break
		}
	}
	if same {
		return 0xDEAD0300 + u64(round), false
	}
	acc = fnv1a64_bytes(acc, g_ss_rej[:])
	return acc, true
}

self_check :: proc "contextless" () -> u64 {
	// 1. SHA3-256("") == a7ffc6f8bf1ed766...
	digest: [32]u8
	empty: [0]u8
	sha3_256(digest[:], empty[:])
	if digest[0] != 0xA7 || digest[1] != 0xFF || digest[2] != 0xC6 || digest[3] != 0xF8 {
		return 0xDEAD0001
	}

	// 2. Forward NTT -> Inverse NTT round-trip identity
	p: Poly
	orig: Poly
	for i := 0; i < KYBER_N; i += 1 {
		v := i16((i * 137 + 41) % KYBER_Q)
		p.coeffs[i] = v
		orig.coeffs[i] = v
	}
	poly_ntt(&p)
	poly_invntt_tomont(&p)
	for i := 0; i < KYBER_N; i += 1 {
		got := i32(montgomery_reduce(i32(p.coeffs[i])))
		got = (got % KYBER_Q + KYBER_Q) % KYBER_Q
		want := (i32(orig.coeffs[i]) % KYBER_Q + KYBER_Q) % KYBER_Q
		if got != want {
			return 0xDEAD0010 + u64(i)
		}
	}
	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	err := self_check()
	if err != 0 do return err

	stages := [3]KemStageFn{
		stage_keygen,
		stage_encaps,
		stage_decaps_and_reject,
	}

	h: u64 = 14695981039346656037
	// 8 full ML-KEM-768 keygen + encaps + decaps + implicit-rejection sessions
	for round: u32 = 0; round < 8; round += 1 {
		for s := 0; s < len(stages); s += 1 {
			ok: bool
			h, ok = stages[s](round, h)
			if !ok do return h
		}
	}
	return h
}
