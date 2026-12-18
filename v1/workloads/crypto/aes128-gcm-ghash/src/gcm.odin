package main

Gcm_Ctx :: struct {
	aes: Aes128_Ctx,
	tbl: Ghash_Table,
}

gcm_init :: proc "contextless" (ctx: ^Gcm_Ctx, key: []u8) {
	aes128_init(&ctx.aes, key)
	zero: [16]u8
	h: [16]u8
	aes128_encrypt_block(&ctx.aes, zero[:], h[:])
	ghash_table_init(&ctx.tbl, h[:])
}

inc32_be :: #force_inline proc "contextless" (ctr: ^[16]u8) {
	v := (u32(ctr[12]) << 24) | (u32(ctr[13]) << 16) | (u32(ctr[14]) << 8) | u32(ctr[15])
	v += 1
	ctr[12] = u8(v >> 24)
	ctr[13] = u8(v >> 16)
	ctr[14] = u8(v >> 8)
	ctr[15] = u8(v)
}

gcm_derive_j0 :: proc "contextless" (ctx: ^Gcm_Ctx, iv: []u8) -> [16]u8 {
	j0: [16]u8
	if len(iv) == 12 {
		for i in 0..<12 {
			j0[i] = iv[i]
		}
		j0[15] = 1
		return j0
	}
	st: Ghash_State
	ghash_init(&st, &ctx.tbl)
	ghash_update(&st, iv)
	ghash_final(&st, 0, u64(len(iv)), j0[:])
	return j0
}

gcm_gctr :: proc "contextless" (ctx: ^Gcm_Ctx, icb: [16]u8, inp: []u8, out: []u8) {
	if len(inp) == 0 do return
	ctr := icb
	off := 0
	n := len(inp)

	in4:  [4][16]u8
	out4: [4][16]u8

	for off + 64 <= n {
		for b in 0..<4 {
			in4[b] = ctr
			inc32_be(&ctr)
		}
		aes128_encrypt_4blocks(&ctx.aes, &in4, &out4)
		for b in 0..<4 {
			base := off + b * 16
			for j in 0..<16 {
				out[base + j] = inp[base + j] ~ out4[b][j]
			}
		}
		off += 64
	}

	if off < n {
		for b in 0..<4 {
			in4[b] = ctr
			inc32_be(&ctr)
		}
		aes128_encrypt_4blocks(&ctx.aes, &in4, &out4)
		rem := n - off
		for i in 0..<rem {
			b := i >> 4
			j := i & 15
			out[off + i] = inp[off + i] ~ out4[b][j]
		}
	}
}

gcm_seal_chunks :: proc "contextless" (
	ctx: ^Gcm_Ctx,
	iv: []u8,
	aad_chunks: [][]u8,
	pt: []u8,
	ct: []u8,
	tag: []u8,
) {
	j0 := gcm_derive_j0(ctx, iv)
	icb := j0
	inc32_be(&icb)

	gcm_gctr(ctx, icb, pt, ct)

	st: Ghash_State
	ghash_init(&st, &ctx.tbl)
	aad_total: u64 = 0
	for chunk in aad_chunks {
		ghash_update(&st, chunk)
		aad_total += u64(len(chunk))
	}
	ghash_pad_block(&st)
	ghash_update(&st, ct[:len(pt)])

	s_blk: [16]u8
	ghash_final(&st, aad_total, u64(len(pt)), s_blk[:])

	e_j0: [16]u8
	aes128_encrypt_block(&ctx.aes, j0[:], e_j0[:])
	for i in 0..<16 {
		tag[i] = s_blk[i] ~ e_j0[i]
	}
}

gcm_open_chunks :: proc "contextless" (
	ctx: ^Gcm_Ctx,
	iv: []u8,
	aad_chunks: [][]u8,
	ct: []u8,
	tag: []u8,
	pt: []u8,
) -> bool {
	j0 := gcm_derive_j0(ctx, iv)

	st: Ghash_State
	ghash_init(&st, &ctx.tbl)
	aad_total: u64 = 0
	for chunk in aad_chunks {
		ghash_update(&st, chunk)
		aad_total += u64(len(chunk))
	}
	ghash_pad_block(&st)
	ghash_update(&st, ct)

	s_blk: [16]u8
	ghash_final(&st, aad_total, u64(len(ct)), s_blk[:])

	e_j0: [16]u8
	aes128_encrypt_block(&ctx.aes, j0[:], e_j0[:])

	diff: u8 = 0
	for i in 0..<16 {
		diff |= (s_blk[i] ~ e_j0[i]) ~ tag[i]
	}
	if diff != 0 {
		for i in 0..<len(ct) {
			pt[i] = 0
		}
		return false
	}

	icb := j0
	inc32_be(&icb)
	gcm_gctr(ctx, icb, ct, pt)
	return true
}
