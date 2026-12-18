package main

GF_R_TABLE := [16]u64{
	0x0000, 0x1c20, 0x3840, 0x2460,
	0x7080, 0x6ca0, 0x48c0, 0x54e0,
	0xe100, 0xfd20, 0xd940, 0xc560,
	0x9180, 0x8da0, 0xa9c0, 0xb5e0,
}

Ghash_Table :: struct {
	m0: [16][2]u64,
}

Ghash_State :: struct {
	tbl:     ^Ghash_Table,
	acc_hi:  u64,
	acc_lo:  u64,
	buf:     [16]u8,
	buf_len: int,
}

load64_be :: #force_inline proc "contextless" (b: []u8) -> u64 {
	return (u64(b[0]) << 56) |
		(u64(b[1]) << 48) |
		(u64(b[2]) << 40) |
		(u64(b[3]) << 32) |
		(u64(b[4]) << 24) |
		(u64(b[5]) << 16) |
		(u64(b[6]) << 8) |
		u64(b[7])
}

store64_be :: #force_inline proc "contextless" (b: []u8, v: u64) {
	b[0] = u8(v >> 56)
	b[1] = u8(v >> 48)
	b[2] = u8(v >> 40)
	b[3] = u8(v >> 32)
	b[4] = u8(v >> 24)
	b[5] = u8(v >> 16)
	b[6] = u8(v >> 8)
	b[7] = u8(v)
}

gf_mul_x :: #force_inline proc "contextless" (hi, lo: u64) -> (u64, u64) {
	lsb := lo & 1
	new_lo := (lo >> 1) | ((hi & 1) << 63)
	new_hi := hi >> 1
	if lsb != 0 {
		new_hi ~= 0xe100000000000000
	}
	return new_hi, new_lo
}

ghash_table_init :: proc "contextless" (tbl: ^Ghash_Table, h: []u8) {
	h_hi := load64_be(h[0:8])
	h_lo := load64_be(h[8:16])
	tbl.m0[0] = {0, 0}
	tbl.m0[8] = {h_hi, h_lo}
	tbl.m0[4][0], tbl.m0[4][1] = gf_mul_x(tbl.m0[8][0], tbl.m0[8][1])
	tbl.m0[2][0], tbl.m0[2][1] = gf_mul_x(tbl.m0[4][0], tbl.m0[4][1])
	tbl.m0[1][0], tbl.m0[1][1] = gf_mul_x(tbl.m0[2][0], tbl.m0[2][1])

	for i := 2; i < 16; i += 1 {
		if (i & (i - 1)) != 0 {
			hb := i & -i
			rest := i ~ hb
			tbl.m0[i][0] = tbl.m0[hb][0] ~ tbl.m0[rest][0]
			tbl.m0[i][1] = tbl.m0[hb][1] ~ tbl.m0[rest][1]
		}
	}
}

ghash_mul_m0 :: #force_inline proc "contextless" (tbl: ^Ghash_Table, x_hi, x_lo: u64) -> (u64, u64) {
	z_hi: u64 = 0
	z_lo: u64 = 0

	for byte_idx := 15; byte_idx >= 0; byte_idx -= 1 {
		b: u8
		if byte_idx >= 8 {
			b = u8(x_lo >> uint((15 - byte_idx) * 8))
		} else {
			b = u8(x_hi >> uint((7 - byte_idx) * 8))
		}

		lo_nib := b & 0x0f
		rem := z_lo & 0x0f
		z_lo = (z_lo >> 4) | ((z_hi & 0x0f) << 60)
		z_hi = (z_hi >> 4) ~ (GF_R_TABLE[rem] << 48)
		z_hi ~= tbl.m0[lo_nib][0]
		z_lo ~= tbl.m0[lo_nib][1]

		hi_nib := b >> 4
		rem = z_lo & 0x0f
		z_lo = (z_lo >> 4) | ((z_hi & 0x0f) << 60)
		z_hi = (z_hi >> 4) ~ (GF_R_TABLE[rem] << 48)
		z_hi ~= tbl.m0[hi_nib][0]
		z_lo ~= tbl.m0[hi_nib][1]
	}
	return z_hi, z_lo
}

ghash_init :: proc "contextless" (st: ^Ghash_State, tbl: ^Ghash_Table) {
	st.tbl = tbl
	st.acc_hi = 0
	st.acc_lo = 0
	st.buf_len = 0
}

ghash_block :: #force_inline proc "contextless" (st: ^Ghash_State, blk: []u8) {
	b_hi := load64_be(blk[0:8])
	b_lo := load64_be(blk[8:16])
	st.acc_hi, st.acc_lo = ghash_mul_m0(st.tbl, st.acc_hi ~ b_hi, st.acc_lo ~ b_lo)
}

ghash_update :: proc "contextless" (st: ^Ghash_State, data: []u8) {
	if len(data) == 0 do return
	d := data
	if st.buf_len > 0 {
		need := 16 - st.buf_len
		take := min(need, len(d))
		for i in 0..<take {
			st.buf[st.buf_len + i] = d[i]
		}
		st.buf_len += take
		d = d[take:]
		if st.buf_len == 16 {
			ghash_block(st, st.buf[:])
			st.buf_len = 0
		}
	}
	for len(d) >= 16 {
		ghash_block(st, d[:16])
		d = d[16:]
	}
	if len(d) > 0 {
		for i in 0..<len(d) {
			st.buf[i] = d[i]
		}
		st.buf_len = len(d)
	}
}

ghash_pad_block :: proc "contextless" (st: ^Ghash_State) {
	if st.buf_len > 0 {
		for i in st.buf_len..<16 {
			st.buf[i] = 0
		}
		ghash_block(st, st.buf[:])
		st.buf_len = 0
	}
}

ghash_final :: proc "contextless" (st: ^Ghash_State, aad_len, ct_len: u64, out: []u8) {
	ghash_pad_block(st)
	len_blk: [16]u8
	store64_be(len_blk[0:8], aad_len * 8)
	store64_be(len_blk[8:16], ct_len * 8)
	ghash_block(st, len_blk[:])
	store64_be(out[0:8], st.acc_hi)
	store64_be(out[8:16], st.acc_lo)
}
