package main

RCON := [11]u8{0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36}

Aes128_Ctx :: struct {
	rk: [176]u8,
}

// Constant-time Boyar-Peralta (2012) bitsliced AES S-box operating on 8 bitplanes.
// q[7] is MSB (x0), q[0] is LSB (x7).
aes_sbox_bitslice :: proc "contextless" (q: ^[8]u64) {
	x0 := q[7]
	x1 := q[6]
	x2 := q[5]
	x3 := q[4]
	x4 := q[3]
	x5 := q[2]
	x6 := q[1]
	x7 := q[0]

	y14 := x3 ~ x5
	y13 := x0 ~ x6
	y9  := x0 ~ x3
	y8  := x0 ~ x5
	t0  := x1 ~ x2
	y1  := t0 ~ x7
	y4  := y1 ~ x3
	y12 := y13 ~ y14
	y2  := y1 ~ x0
	y5  := y1 ~ x6
	y3  := y5 ~ y8
	t1  := x4 ~ y12
	y15 := t1 ~ x5
	y20 := t1 ~ x1
	y6  := y15 ~ x7
	y10 := y15 ~ t0
	y11 := y20 ~ y9
	y7  := x7 ~ y11
	y17 := y10 ~ y11
	y19 := y10 ~ y8
	y16 := t0 ~ y11
	y21 := y13 ~ y16
	y18 := x0 ~ y16

	t2  := y12 & y15
	t3  := y3 & y6
	t4  := t3 ~ t2
	t5  := y4 & x7
	t6  := t5 ~ t2
	t7  := y13 & y16
	t8  := y5 & y1
	t9  := t8 ~ t7
	t10 := y2 & y7
	t11 := t10 ~ t7
	t12 := y9 & y11
	t13 := y14 & y17
	t14 := t13 ~ t12
	t15 := y8 & y10
	t16 := t15 ~ t12
	t17 := t4 ~ t14
	t18 := t6 ~ t16
	t19 := t9 ~ t14
	t20 := t11 ~ t16
	t21 := t17 ~ y20
	t22 := t18 ~ y19
	t23 := t19 ~ y21
	t24 := t20 ~ y18

	t25 := t21 ~ t22
	t26 := t21 & t23
	t27 := t24 ~ t26
	t28 := t25 & t27
	t29 := t28 ~ t22
	t30 := t23 ~ t24
	t31 := t22 ~ t26
	t32 := t31 & t30
	t33 := t32 ~ t24
	t34 := t23 ~ t33
	t35 := t27 ~ t33
	t36 := t24 & t35
	t37 := t36 ~ t34
	t38 := t27 ~ t36
	t39 := t29 & t38
	t40 := t25 ~ t39

	t41 := t40 ~ t37
	t42 := t29 ~ t33
	t43 := t29 ~ t40
	t44 := t33 ~ t37
	t45 := t42 ~ t41
	z0  := t44 & y15
	z1  := t37 & y6
	z2  := t33 & x7
	z3  := t43 & y16
	z4  := t40 & y1
	z5  := t29 & y7
	z6  := t42 & y11
	z7  := t45 & y17
	z8  := t41 & y10
	z9  := t44 & y12
	z10 := t37 & y3
	z11 := t33 & y4
	z12 := t43 & y13
	z13 := t40 & y5
	z14 := t29 & y2
	z15 := t42 & y9
	z16 := t45 & y14
	z17 := t41 & y8

	t46 := z15 ~ z16
	t47 := z10 ~ z11
	t48 := z5 ~ z13
	t49 := z9 ~ z10
	t50 := z2 ~ z12
	t51 := z2 ~ z5
	t52 := z7 ~ z8
	t53 := z0 ~ z3
	t54 := z6 ~ z7
	t55 := z16 ~ z17
	t56 := z12 ~ t48
	t57 := t50 ~ t53
	t58 := z4 ~ t46
	t59 := z3 ~ t54
	t60 := t46 ~ t57
	t61 := z14 ~ t57
	t62 := t52 ~ t58
	t63 := t49 ~ t58
	t64 := z4 ~ t59
	t65 := t61 ~ t62
	t66 := z1 ~ t63
	s0  := t59 ~ t63
	s6  := t56 ~ (t62 ~ ~u64(0))
	s7  := t48 ~ (t60 ~ ~u64(0))
	t67 := t64 ~ t65
	s3  := t53 ~ t66
	s4  := t51 ~ t66
	s5  := t47 ~ t65
	s1  := t64 ~ (s3 ~ ~u64(0))
	s2  := t55 ~ (t67 ~ ~u64(0))

	q[7] = s0
	q[6] = s1
	q[5] = s2
	q[4] = s3
	q[3] = s4
	q[2] = s5
	q[1] = s6
	q[0] = s7
}

// Constant-time single-byte S-box evaluation via the bitsliced circuit (used in key schedule).
aes_sbox_byte :: proc "contextless" (b: u8) -> u8 {
	q: [8]u64
	for k in 0..<8 {
		if ((b >> uint(k)) & 1) != 0 {
			q[k] = 1
		}
	}
	aes_sbox_bitslice(&q)
	res: u8 = 0
	for k in 0..<8 {
		res |= u8(q[k] & 1) << uint(k)
	}
	return res
}

aes128_init :: proc "contextless" (ctx: ^Aes128_Ctx, key: []u8) {
	for i in 0..<16 {
		ctx.rk[i] = key[i]
	}
	for i in 4..<44 {
		prev := (i - 1) * 4
		t0 := ctx.rk[prev]
		t1 := ctx.rk[prev + 1]
		t2 := ctx.rk[prev + 2]
		t3 := ctx.rk[prev + 3]
		if (i & 3) == 0 {
			tmp := t0
			t0 = aes_sbox_byte(t1) ~ RCON[i >> 2]
			t1 = aes_sbox_byte(t2)
			t2 = aes_sbox_byte(t3)
			t3 = aes_sbox_byte(tmp)
		}
		dst := i * 4
		src := (i - 4) * 4
		ctx.rk[dst]     = ctx.rk[src]     ~ t0
		ctx.rk[dst + 1] = ctx.rk[src + 1] ~ t1
		ctx.rk[dst + 2] = ctx.rk[src + 2] ~ t2
		ctx.rk[dst + 3] = ctx.rk[src + 3] ~ t3
	}
}

shift_rows_word :: #force_inline proc "contextless" (x: u64) -> u64 {
	r0 := x & 0x000f_000f_000f_000f
	r1 := x & 0x00f0_00f0_00f0_00f0
	r2 := x & 0x0f00_0f00_0f00_0f00
	r3 := x & 0xf000_f000_f000_f000
	return r0 |
		(r1 >> 16) | ((r1 & 0x00f0) << 48) |
		(r2 >> 32) | (r2 << 32) |
		(r3 << 16) | (r3 >> 48)
}

mix_columns_bitslice :: #force_inline proc "contextless" (q: ^[8]u64) {
	t: [8]u64
	d: [8]u64
	for k in 0..<8 {
		x0 := q[k]
		x1 := ((x0 & 0xfff0_fff0_fff0_fff0) >> 4)  | ((x0 & 0x000f_000f_000f_000f) << 12)
		x2 := ((x0 & 0xff00_ff00_ff00_ff00) >> 8)  | ((x0 & 0x00ff_00ff_00ff_00ff) << 8)
		x3 := ((x0 & 0xf000_f000_f000_f000) >> 12) | ((x0 & 0x0fff_0fff_0fff_0fff) << 4)
		t[k] = x0 ~ x1 ~ x2 ~ x3
		d[k] = x0 ~ x1
	}
	m := d[7]
	xd: [8]u64
	xd[0] = m
	xd[1] = d[0] ~ m
	xd[2] = d[1]
	xd[3] = d[2] ~ m
	xd[4] = d[3] ~ m
	xd[5] = d[4]
	xd[6] = d[5]
	xd[7] = d[6]

	for k in 0..<8 {
		q[k] = q[k] ~ t[k] ~ xd[k]
	}
}

add_round_key_bitslice :: #force_inline proc "contextless" (q: ^[8]u64, rk: []u8) {
	rkp: [8]u64
	for j in 0..<16 {
		b := u64(rk[j])
		shift := uint(j * 4)
		for k in 0..<8 {
			bit := (b >> uint(k)) & 1
			if bit != 0 {
				rkp[k] |= u64(0xf) << shift
			}
		}
	}
	for k in 0..<8 {
		q[k] ~= rkp[k]
	}
}

// Encrypt 4 independent 16-byte blocks in parallel using bitsliced AES-128.
aes128_encrypt_4blocks :: proc "contextless" (ctx: ^Aes128_Ctx, inp: ^[4][16]u8, out: ^[4][16]u8) {
	q: [8]u64
	for b in 0..<4 {
		for j in 0..<16 {
			val := u64(inp[b][j])
			pos := uint(j * 4 + b)
			for k in 0..<8 {
				q[k] |= ((val >> uint(k)) & 1) << pos
			}
		}
	}

	add_round_key_bitslice(&q, ctx.rk[0:16])

	for r in 1..<10 {
		aes_sbox_bitslice(&q)
		for k in 0..<8 {
			q[k] = shift_rows_word(q[k])
		}
		mix_columns_bitslice(&q)
		add_round_key_bitslice(&q, ctx.rk[r*16 : (r+1)*16])
	}

	aes_sbox_bitslice(&q)
	for k in 0..<8 {
		q[k] = shift_rows_word(q[k])
	}
	add_round_key_bitslice(&q, ctx.rk[160:176])

	for b in 0..<4 {
		for j in 0..<16 {
			pos := uint(j * 4 + b)
			val: u8 = 0
			for k in 0..<8 {
				val |= u8((q[k] >> pos) & 1) << uint(k)
			}
			out[b][j] = val
		}
	}
}

// Encrypt a single 16-byte block via the bitsliced engine.
aes128_encrypt_block :: proc "contextless" (ctx: ^Aes128_Ctx, inp: []u8, out: []u8) {
	in4:  [4][16]u8
	out4: [4][16]u8
	for i in 0..<16 {
		in4[0][i] = inp[i]
	}
	aes128_encrypt_4blocks(ctx, &in4, &out4)
	for i in 0..<16 {
		out[i] = out4[0][i]
	}
}
