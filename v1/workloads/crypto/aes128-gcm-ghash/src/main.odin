package main

fnv1a64_mix :: proc "contextless" (h: u64, data: []u8) -> u64 {
	acc := h
	for b in data {
		acc ~= u64(b)
		acc *= 0x100000001b3
	}
	return acc
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_nist_vectors() do return 0

	checksum: u64 = 0xcbf29ce484222325
	key:  [16]u8
	iv16: [16]u8
	pt:   [1024]u8
	ct:   [1024]u8
	dec:  [1024]u8
	aad0: [64]u8
	aad1: [48]u8
	aad2: [32]u8
	tag:  [16]u8

	for round in 0..<48 {
		for i in 0..<16 {
			key[i] = u8((round * 41 + i * 17 + 3) & 0xff)
			iv16[i] = u8((round * 29 + i * 11 + 5) & 0xff)
		}
		pt_len := 64 + ((round * 97 + 19) % 960)
		for i in 0..<pt_len {
			pt[i] = u8((i * 61 + round * 23 + 9) & 0xff)
		}
		for i in 0..<64 do aad0[i] = u8((i * 13 + round) & 0xff)
		for i in 0..<48 do aad1[i] = u8((i * 19 + round * 3) & 0xff)
		for i in 0..<32 do aad2[i] = u8((i * 37 + round * 7) & 0xff)

		iv_len := (round & 3) == 0 ? 16 : 12
		ctx: Gcm_Ctx
		gcm_init(&ctx, key[:])

		aad_chunks := [3][]u8{
			aad0[:(round * 11) % 64 + 1],
			aad1[:(round * 7) % 48],
			aad2[:(round * 5) % 32 + 1],
		}
		n_aad := (round % 3) + 1

		gcm_seal_chunks(&ctx, iv16[:iv_len], aad_chunks[:n_aad], pt[:pt_len], ct[:pt_len], tag[:])
		checksum = fnv1a64_mix(checksum, ct[:pt_len])
		checksum = fnv1a64_mix(checksum, tag[:])

		if !gcm_open_chunks(&ctx, iv16[:iv_len], aad_chunks[:n_aad], ct[:pt_len], tag[:], dec[:pt_len]) {
			return 0
		}
		if !eq_bytes(dec[:pt_len], pt[:pt_len]) do return 0

		if (round & 3) == 0 {
			ct[pt_len >> 1] ~= 0x40
			if gcm_open_chunks(&ctx, iv16[:iv_len], aad_chunks[:n_aad], ct[:pt_len], tag[:], dec[:pt_len]) {
				return 0
			}
			checksum ~= 0x9e3779b97f4a7c15
		}
	}

	return checksum
}
