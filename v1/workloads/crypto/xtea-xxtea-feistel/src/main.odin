package main

fnv1a64_words :: proc "contextless" (h: u64, words: []u32) -> u64 {
	acc := h
	for w in words {
		acc ~= u64(w)
		acc *= 0x100000001b3
	}
	return acc
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_tea_vectors() do return 0xDEAD000600000001

	checksum: u64 = 0xcbf29ce484222325
	key:    [4]u32
	pt:     [128]u32
	ct_cbc: [128]u32
	ct_ctr: [128]u32
	dec:    [128]u32
	xx_buf: [64]u32

	for round in 0..<128 {
		for i in 0..<4 {
			key[i] = u32(round) * 0x9e3779b9 + u32(i) * 0x85ebca6b
		}
		iv := [2]u32{u32(round * 17 + 1), u32(round * 31 + 3)}

		n_words := 8 + ((round * 6) % 120) // even count 8..126
		for i in 0..<n_words {
			pt[i] = u32(i) * 0x27d4eb2d + u32(round) * 0x165667b1
		}

		// XTEA-CBC roundtrip
		xtea_cbc_encrypt(&key, iv, pt[:n_words], ct_cbc[:n_words])
		xtea_cbc_decrypt(&key, iv, ct_cbc[:n_words], dec[:n_words])
		for i in 0..<n_words {
			if dec[i] != pt[i] do return 0xDEAD000600000002
		}

		// XTEA-CTR roundtrip
		xtea_ctr_xor(&key, iv, pt[:n_words], ct_ctr[:n_words])
		xtea_ctr_xor(&key, iv, ct_ctr[:n_words], dec[:n_words])
		for i in 0..<n_words {
			if dec[i] != pt[i] do return 0xDEAD000600000003
		}

		// XXTEA variable-length word-array roundtrip (lengths 2..64)
		xx_len := 2 + (round % 63)
		for i in 0..<xx_len {
			xx_buf[i] = ct_cbc[i] ~ ct_ctr[i]
			dec[i] = xx_buf[i]
		}
		xxtea_encrypt(xx_buf[:xx_len], &key)
		checksum = fnv1a64_words(checksum, xx_buf[:xx_len])
		xxtea_decrypt(xx_buf[:xx_len], &key)
		for i in 0..<xx_len {
			if xx_buf[i] != dec[i] do return 0xDEAD000600000004
		}

		checksum = fnv1a64_words(checksum, ct_cbc[:n_words])
	}

	return checksum
}
