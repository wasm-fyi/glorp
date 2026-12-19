package main

MSG_SIZE :: 8192
AD_SIZE  :: 137

g_pt:  [MSG_SIZE]u8
g_ct:  [MSG_SIZE]u8
g_dec: [MSG_SIZE]u8
g_ad:  [AD_SIZE]u8

fnv1a64_bytes :: proc "contextless" (h_in: u64, data: []u8) -> u64 {
	h := h_in
	for b in data {
		h ~= u64(b)
		h *= 1099511628211
	}
	return h
}

verify_aegis128l_kat :: proc "contextless" () -> bool {
	// 1. Canonical all-zero key/nonce/16B-zero plaintext KAT
	zero_k := u8x16{}
	zero_n := u8x16{}
	pt1: [16]u8
	ct1: [16]u8
	dec1: [16]u8
	exp_ct1 := [16]u8{
		0x41, 0xde, 0x90, 0x00, 0xa7, 0xb5, 0xe4, 0x0e,
		0x2d, 0x68, 0xbb, 0x64, 0xd9, 0x9e, 0xbb, 0x19,
	}
	exp_tag1 := [16]u8{
		0xf4, 0xd9, 0x97, 0xcc, 0x9b, 0x94, 0x22, 0x7a,
		0xda, 0x4f, 0xe4, 0x16, 0x54, 0x22, 0xb1, 0xc8,
	}
	tag1 := aegis128l_encrypt(zero_k, zero_n, nil, pt1[:], ct1[:])
	for i := 0; i < 16; i += 1 {
		if ct1[i] != exp_ct1[i] || tag1[i] != exp_tag1[i] {
			return false
		}
	}
	if !aegis128l_decrypt(zero_k, zero_n, nil, ct1[:], dec1[:], tag1) {
		return false
	}
	for i := 0; i < 16; i += 1 {
		if dec1[i] != 0 {
			return false
		}
	}

	// 2. Non-zero key/nonce + 8-byte AD + 48-byte message KAT
	k2 := u8x16{0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15}
	n2 := u8x16{16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31}
	ad2 := [8]u8{'a', 'e', 'g', 'i', 's', '-', 'a', 'd'}
	pt2: [48]u8
	ct2: [48]u8
	dec2: [48]u8
	for i := 0; i < 48; i += 1 {
		pt2[i] = u8(i)
	}
	exp_tag2 := [16]u8{
		0xdc, 0x63, 0x0d, 0xd3, 0x77, 0x41, 0x2b, 0x64,
		0xe6, 0x8b, 0xab, 0x96, 0x44, 0x6d, 0x3b, 0xa4,
	}
	tag2 := aegis128l_encrypt(k2, n2, ad2[:], pt2[:], ct2[:])
	for i := 0; i < 16; i += 1 {
		if tag2[i] != exp_tag2[i] {
			return false
		}
	}
	if !aegis128l_decrypt(k2, n2, ad2[:], ct2[:], dec2[:], tag2) {
		return false
	}
	for i := 0; i < 48; i += 1 {
		if dec2[i] != pt2[i] {
			return false
		}
	}
	// Verify forged tag fails authentication
	bad_tag := tag2
	bad_tag[0] ~= 0x01
	if aegis128l_decrypt(k2, n2, ad2[:], ct2[:], dec2[:], bad_tag) {
		return false
	}

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_aegis128l_kat() {
		return 0xDEAD0001
	}

	hash: u64 = 14695981039346656037
	lengths := [4]int{64, 519, 2048, MSG_SIZE}

	for iter := 0; iter < 4; iter += 1 {
		msg_len := lengths[iter]
		rng := u32(0x13579BDF) ~ (u32(iter) * 0x9E3779B9)
		for i := 0; i < AD_SIZE; i += 1 {
			rng ~= rng << 13
			rng ~= rng >> 17
			rng ~= rng << 5
			g_ad[i] = u8(rng & 0xFF)
		}
		for i := 0; i < msg_len; i += 1 {
			rng ~= rng << 13
			rng ~= rng >> 17
			rng ~= rng << 5
			g_pt[i] = u8(rng & 0xFF)
		}

		key := u8x16{
			0x10 + u8(iter), 0x22, 0x34, 0x46, 0x58, 0x6A, 0x7C, 0x8E,
			0x91, 0xA3, 0xB5, 0xC7, 0xD9, 0xEB, 0xFD, 0x0F,
		}
		nonce := u8x16{
			0xAA, 0xBB, 0xCC, u8(iter), 0xEE, 0xFF, 0x01, 0x23,
			0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF, 0xFE, 0xDC,
		}

		tag := aegis128l_encrypt(key, nonce, g_ad[:], g_pt[:msg_len], g_ct[:msg_len])
		if !aegis128l_decrypt(key, nonce, g_ad[:], g_ct[:msg_len], g_dec[:msg_len], tag) {
			return 0xDEAD0010 + u64(iter)
		}
		for i := 0; i < msg_len; i += 1 {
			if g_dec[i] != g_pt[i] {
				return 0xDEAD0020 + u64(iter)
			}
		}

		hash = fnv1a64_bytes(hash, tag[:])
		hash = fnv1a64_bytes(hash, g_ct[:msg_len])
	}

	return hash
}
