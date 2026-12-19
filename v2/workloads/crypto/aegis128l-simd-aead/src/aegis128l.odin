package main

AEGIS_C0 :: u8x16{
	0x00, 0x01, 0x01, 0x02, 0x03, 0x05, 0x08, 0x0d,
	0x15, 0x22, 0x37, 0x59, 0x90, 0xe9, 0x79, 0x62,
}

AEGIS_C1 :: u8x16{
	0xdb, 0x3d, 0x18, 0x55, 0x6d, 0xc2, 0x2f, 0xf1,
	0x20, 0x11, 0x31, 0x42, 0x73, 0xb5, 0x28, 0xdd,
}

Aegis128L :: struct {
	s: [8]u8x16,
}

load_u8x16 :: proc "contextless" (src: []u8) -> u8x16 {
	arr: [16]u8
	for i := 0; i < 16 && i < len(src); i += 1 {
		arr[i] = src[i]
	}
	return transmute(u8x16)arr
}

store_u8x16 :: proc "contextless" (dst: []u8, v: u8x16) {
	arr := transmute([16]u8)v
	for i := 0; i < 16 && i < len(dst); i += 1 {
		dst[i] = arr[i]
	}
}

aegis128l_update :: proc "contextless" (st: ^Aegis128L, m0, m1: u8x16) {
	s0 := aes_round_simd(st.s[7], st.s[0]) ~ m0
	s1 := aes_round_simd(st.s[0], st.s[1])
	s2 := aes_round_simd(st.s[1], st.s[2])
	s3 := aes_round_simd(st.s[2], st.s[3])
	s4 := aes_round_simd(st.s[3], st.s[4]) ~ m1
	s5 := aes_round_simd(st.s[4], st.s[5])
	s6 := aes_round_simd(st.s[5], st.s[6])
	s7 := aes_round_simd(st.s[6], st.s[7])

	st.s[0] = s0
	st.s[1] = s1
	st.s[2] = s2
	st.s[3] = s3
	st.s[4] = s4
	st.s[5] = s5
	st.s[6] = s6
	st.s[7] = s7
}

aegis128l_init :: proc "contextless" (st: ^Aegis128L, key, nonce: u8x16) {
	kn := key ~ nonce
	st.s[0] = kn
	st.s[1] = AEGIS_C1
	st.s[2] = AEGIS_C0
	st.s[3] = AEGIS_C1
	st.s[4] = kn
	st.s[5] = key ~ AEGIS_C0
	st.s[6] = key ~ AEGIS_C1
	st.s[7] = key ~ AEGIS_C0

	for _ in 0..<10 {
		aegis128l_update(st, nonce, key)
	}
}

aegis128l_absorb_ad :: proc "contextless" (st: ^Aegis128L, ad: []u8) {
	pos := 0
	for pos + 32 <= len(ad) {
		m0 := load_u8x16(ad[pos : pos+16])
		m1 := load_u8x16(ad[pos+16 : pos+32])
		aegis128l_update(st, m0, m1)
		pos += 32
	}
	if pos < len(ad) {
		blk: [32]u8
		rem := len(ad) - pos
		for i := 0; i < rem; i += 1 {
			blk[i] = ad[pos+i]
		}
		m0 := load_u8x16(blk[0:16])
		m1 := load_u8x16(blk[16:32])
		aegis128l_update(st, m0, m1)
	}
}

aegis128l_finalize :: proc "contextless" (st: ^Aegis128L, ad_bytes, msg_bytes: u64) -> [16]u8 {
	ad_bits := ad_bytes * 8
	msg_bits := msg_bytes * 8
	len_blk: [16]u8
	for i := 0; i < 8; i += 1 {
		len_blk[i] = u8((ad_bits >> u32(i * 8)) & 0xFF)
		len_blk[8+i] = u8((msg_bits >> u32(i * 8)) & 0xFF)
	}
	tmp := st.s[2] ~ (transmute(u8x16)len_blk)
	for _ in 0..<7 {
		aegis128l_update(st, tmp, tmp)
	}
	tag_v := st.s[0] ~ st.s[1] ~ st.s[2] ~ st.s[3] ~ st.s[4] ~ st.s[5] ~ st.s[6]
	return transmute([16]u8)tag_v
}

aegis128l_encrypt :: proc "contextless" (key, nonce: u8x16, ad, pt, ct: []u8) -> [16]u8 {
	st: Aegis128L
	aegis128l_init(&st, key, nonce)
	aegis128l_absorb_ad(&st, ad)

	pos := 0
	for pos + 32 <= len(pt) {
		p0 := load_u8x16(pt[pos : pos+16])
		p1 := load_u8x16(pt[pos+16 : pos+32])
		z0 := st.s[6] ~ st.s[1] ~ (st.s[2] & st.s[3])
		z1 := st.s[2] ~ st.s[5] ~ (st.s[6] & st.s[7])
		store_u8x16(ct[pos : pos+16], p0 ~ z0)
		store_u8x16(ct[pos+16 : pos+32], p1 ~ z1)
		aegis128l_update(&st, p0, p1)
		pos += 32
	}

	if pos < len(pt) {
		pblk: [32]u8
		cblk: [32]u8
		rem := len(pt) - pos
		for i := 0; i < rem; i += 1 {
			pblk[i] = pt[pos+i]
		}
		p0 := load_u8x16(pblk[0:16])
		p1 := load_u8x16(pblk[16:32])
		z0 := st.s[6] ~ st.s[1] ~ (st.s[2] & st.s[3])
		z1 := st.s[2] ~ st.s[5] ~ (st.s[6] & st.s[7])
		store_u8x16(cblk[0:16], p0 ~ z0)
		store_u8x16(cblk[16:32], p1 ~ z1)
		for i := 0; i < rem; i += 1 {
			ct[pos+i] = cblk[i]
		}
		aegis128l_update(&st, p0, p1)
	}

	return aegis128l_finalize(&st, u64(len(ad)), u64(len(pt)))
}

aegis128l_decrypt :: proc "contextless" (key, nonce: u8x16, ad, ct, pt: []u8, expected_tag: [16]u8) -> bool {
	st: Aegis128L
	aegis128l_init(&st, key, nonce)
	aegis128l_absorb_ad(&st, ad)

	pos := 0
	for pos + 32 <= len(ct) {
		c0 := load_u8x16(ct[pos : pos+16])
		c1 := load_u8x16(ct[pos+16 : pos+32])
		z0 := st.s[6] ~ st.s[1] ~ (st.s[2] & st.s[3])
		z1 := st.s[2] ~ st.s[5] ~ (st.s[6] & st.s[7])
		p0 := c0 ~ z0
		p1 := c1 ~ z1
		store_u8x16(pt[pos : pos+16], p0)
		store_u8x16(pt[pos+16 : pos+32], p1)
		aegis128l_update(&st, p0, p1)
		pos += 32
	}

	if pos < len(ct) {
		cblk: [32]u8
		pblk: [32]u8
		rem := len(ct) - pos
		for i := 0; i < rem; i += 1 {
			cblk[i] = ct[pos+i]
		}
		c0 := load_u8x16(cblk[0:16])
		c1 := load_u8x16(cblk[16:32])
		z0 := st.s[6] ~ st.s[1] ~ (st.s[2] & st.s[3])
		z1 := st.s[2] ~ st.s[5] ~ (st.s[6] & st.s[7])
		store_u8x16(pblk[0:16], c0 ~ z0)
		store_u8x16(pblk[16:32], c1 ~ z1)
		for i := 0; i < rem; i += 1 {
			pt[pos+i] = pblk[i]
		}
		// Zero-out padding bytes before state update
		for i := rem; i < 32; i += 1 {
			pblk[i] = 0
		}
		aegis128l_update(&st, load_u8x16(pblk[0:16]), load_u8x16(pblk[16:32]))
	}

	tag := aegis128l_finalize(&st, u64(len(ad)), u64(len(ct)))
	diff: u8 = 0
	for i := 0; i < 16; i += 1 {
		diff |= tag[i] ~ expected_tag[i]
	}
	return diff == 0
}
