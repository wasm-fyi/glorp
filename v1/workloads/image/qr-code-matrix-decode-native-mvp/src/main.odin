package main

g_gf:      GF256
g_qr_enc:  QrMatrix
g_qr_dec:  QrMatrix
g_cam_img: [N_PIX]u8
g_loc:     LocatorScratch

@(export)
benchmark :: proc "c" () -> u64 {
	gf256_init(&g_gf)

	p0 := [12]u8{'G','L','O','R','P','-','Q','R','-','V','1','!'}
	p1 := [21]u8{'W','A','S','M','2','-','R','E','E','D','-','S','O','L','O','M','O','N','-','O','K'}
	p2 := [34]u8{'P','E','R','S','P','E','C','T','I','V','E','-','H','O','M','O','G','R','A','P','H','Y','-','V','E','R','I','F','I','E','D','-','2','6'}

	h: u64 = 14695981039346656037
	cw_buf: [80]u8
	out_payload: [64]u8

	for scene_id in 0..<3 {
		spec := QR_SPECS[scene_id]
		payload: []u8
		switch scene_id {
		case 0: payload = p0[:]
		case 1: payload = p1[:]
		case 2: payload = p2[:]
		}

		// 1. Encode QR matrix with GF(256) RS parity & render onto tilted, shaded camera image with damage
		encode_qr_matrix(&g_gf, spec, payload, &g_qr_enc)
		render_qr_camera_scene(scene_id, &g_qr_enc, &g_cam_img)

		// 2. SIMD128 adaptive thresholding + 1:1:3:1:1 finder pattern scan
		adaptive_threshold_simd(&g_cam_img, &g_loc)
		tl, tr, bl, mod_size, fok := find_qr_finder_corners(&g_loc)
		if !fok {
			return 0xDEAD0001 + u64(scene_id)
		}

		// 3. Solve 4-pt perspective homography & sample NxN module grid
		if !sample_qr_grid(&g_loc, spec, tl, tr, bl, mod_size, &g_qr_dec) {
			return 0xDEAD0010 + u64(scene_id)
		}

		// 4. Decode BCH(15,5) format word (pick copy with smaller Hamming distance)
		w1, w2 := read_format_words(&g_qr_dec)
		_, mask1, d1 := decode_format_word(w1)
		_, mask2, d2 := decode_format_word(w2)
		mask_id := d1 <= d2 ? int(mask1) : int(mask2)

		// 5. Unmask codewords and run GF(256) Berlekamp-Massey + Chien + Forney RS error correction
		extract_codewords_unmasked(&g_qr_dec, mask_id, cw_buf[:spec.total_cw])
		corrected, rs_ok := rs_decode_block(&g_gf, cw_buf[:spec.total_cw], spec.ec_cw)
		if !rs_ok || corrected == 0 {
			return 0xDEAD0020 + u64(scene_id)
		}

		// 6. Decode Byte-mode payload and verify exact match with original input string
		dec_len, dec_ok := decode_byte_mode_payload(cw_buf[:spec.data_cw], out_payload[:])
		if !dec_ok || dec_len != len(payload) {
			return 0xDEAD0030 + u64(scene_id)
		}
		for i in 0..<dec_len {
			if out_payload[i] != payload[i] {
				return 0xDEAD0040 + u64(scene_id)
			}
		}

		h = fnv1a64_u64(h, u64(spec.version))
		h = fnv1a64_u64(h, u64(corrected))
		h = fnv1a64_u64(h, u64(mask_id))
		h = fnv1a64_u64(h, u64(i32(tl.x * 16)) | (u64(i32(tl.y * 16)) << 16))
		h = fnv1a64_u64(h, u64(i32(tr.x * 16)) | (u64(i32(tr.y * 16)) << 16))
		h = fnv1a64_u64(h, u64(i32(bl.x * 16)) | (u64(i32(bl.y * 16)) << 16))
		h = fnv1a64_bytes(h, out_payload[:dec_len])
	}

	return h
}
