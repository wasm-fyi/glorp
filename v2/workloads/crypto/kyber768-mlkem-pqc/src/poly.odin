package main

Poly :: struct {
	coeffs: [256]i16,
}

PolyVec :: struct {
	vec: [KYBER_K]Poly,
}

poly_reduce :: proc "contextless" (r: ^Poly) {
	for i := 0; i < 256; i += 8 {
		v := load_i16x8(&r.coeffs, i)
		store_i16x8(&r.coeffs, i, barrett_reduce_8x(v))
	}
}

poly_add :: proc "contextless" (r: ^Poly, a: ^Poly, b: ^Poly) {
	for i := 0; i < 256; i += 8 {
		va := load_i16x8(&a.coeffs, i)
		vb := load_i16x8(&b.coeffs, i)
		store_i16x8(&r.coeffs, i, va + vb)
	}
}

poly_sub :: proc "contextless" (r: ^Poly, a: ^Poly, b: ^Poly) {
	for i := 0; i < 256; i += 8 {
		va := load_i16x8(&a.coeffs, i)
		vb := load_i16x8(&b.coeffs, i)
		store_i16x8(&r.coeffs, i, va - vb)
	}
}

poly_tomont :: proc "contextless" (r: ^Poly) {
	for i := 0; i < 256; i += 8 {
		v := load_i16x8(&r.coeffs, i)
		store_i16x8(&r.coeffs, i, fqmul_8x_scalar(v, KYBER_MONT_R2))
	}
}

poly_ntt :: proc "contextless" (r: ^Poly) {
	ntt_forward(&r.coeffs)
	poly_reduce(r)
}

poly_invntt_tomont :: proc "contextless" (r: ^Poly) {
	ntt_inverse_tomont(&r.coeffs)
}

poly_basemul_montgomery :: proc "contextless" (r: ^Poly, a: ^Poly, b: ^Poly) {
	for i := 0; i < 64; i += 1 {
		zeta := KYBER_ZETAS[64 + i]
		basemul(&r.coeffs, 4 * i, &a.coeffs, &b.coeffs, zeta)
		basemul(&r.coeffs, 4 * i + 2, &a.coeffs, &b.coeffs, -zeta)
	}
}

// Centered Binomial Distribution CBD_eta for eta = 2 (128 bytes -> 256 coeffs in [-2, 2])
poly_cbd2 :: proc "contextless" (r: ^Poly, buf: []u8) {
	for i := 0; i < 32; i += 1 {
		t := u32(buf[4 * i + 0]) |
			(u32(buf[4 * i + 1]) << 8) |
			(u32(buf[4 * i + 2]) << 16) |
			(u32(buf[4 * i + 3]) << 24)
		d := t & 0x55555555
		d += (t >> 1) & 0x55555555
		for j := 0; j < 8; j += 1 {
			a := i16((d >> u32(4 * j)) & 0x3)
			b := i16((d >> u32(4 * j + 2)) & 0x3)
			r.coeffs[8 * i + j] = a - b
		}
	}
}

poly_getnoise_eta :: proc "contextless" (r: ^Poly, seed: []u8, nonce: u8) {
	buf: [128]u8
	shake256_prf(buf[:], seed, nonce)
	poly_cbd2(r, buf[:])
}

// Compress polynomial to d_v = 4 bits (128 bytes)
poly_compress :: proc "contextless" (r: []u8, a: ^Poly) {
	t: [8]u8
	idx := 0
	for i := 0; i < 32; i += 1 {
		for j := 0; j < 8; j += 1 {
			u := i32(a.coeffs[8 * i + j])
			u += (u >> 31) & KYBER_Q
			d0 := u64(u) << 4
			d0 += 1665
			d0 *= 80635
			d0 >>= 28
			t[j] = u8(d0 & 0x0F)
		}
		r[idx + 0] = t[0] | (t[1] << 4)
		r[idx + 1] = t[2] | (t[3] << 4)
		r[idx + 2] = t[4] | (t[5] << 4)
		r[idx + 3] = t[6] | (t[7] << 4)
		idx += 4
	}
}

// Decompress polynomial from d_v = 4 bits (128 bytes)
poly_decompress :: proc "contextless" (r: ^Poly, a: []u8) {
	for i := 0; i < 128; i += 1 {
		b := a[i]
		r.coeffs[2 * i + 0] = i16((u32(b & 0x0F) * KYBER_Q + 8) >> 4)
		r.coeffs[2 * i + 1] = i16((u32(b >> 4) * KYBER_Q + 8) >> 4)
	}
}

// 12-bit canonical serialization (384 bytes)
poly_tobytes :: proc "contextless" (r: []u8, a: ^Poly) {
	for i := 0; i < 128; i += 1 {
		t0 := i32(a.coeffs[2 * i + 0])
		t0 += (t0 >> 31) & KYBER_Q
		t1 := i32(a.coeffs[2 * i + 1])
		t1 += (t1 >> 31) & KYBER_Q
		r[3 * i + 0] = u8(t0)
		r[3 * i + 1] = u8((t0 >> 8) | (t1 << 4))
		r[3 * i + 2] = u8(t1 >> 4)
	}
}

// 12-bit deserialization with FIPS 203 canonical modulus check (< Q)
poly_frombytes :: proc "contextless" (r: ^Poly, a: []u8) -> bool {
	valid := true
	for i := 0; i < 128; i += 1 {
		b0 := u16(a[3 * i + 0])
		b1 := u16(a[3 * i + 1])
		b2 := u16(a[3 * i + 2])
		t0 := (b0 | (b1 << 8)) & 0xFFF
		t1 := ((b1 >> 4) | (b2 << 4)) & 0xFFF
		if t0 >= KYBER_Q || t1 >= KYBER_Q {
			valid = false
		}
		r.coeffs[2 * i + 0] = i16(t0)
		r.coeffs[2 * i + 1] = i16(t1)
	}
	return valid
}

// Message (32 bytes) <-> polynomial encoding
poly_frommsg :: proc "contextless" (r: ^Poly, msg: []u8) {
	for i := 0; i < 32; i += 1 {
		b := msg[i]
		for j := 0; j < 8; j += 1 {
			mask := -i16((b >> u32(j)) & 1)
			r.coeffs[8 * i + j] = mask & ((KYBER_Q + 1) / 2)
		}
	}
}

poly_tomsg :: proc "contextless" (msg: []u8, a: ^Poly) {
	for i := 0; i < 32; i += 1 {
		m: u8 = 0
		for j := 0; j < 8; j += 1 {
			t := i32(a.coeffs[8 * i + j])
			t += (t >> 31) & KYBER_Q
			t = ((t << 1) + KYBER_Q / 2) / KYBER_Q
			m |= u8(t & 1) << u32(j)
		}
		msg[i] = m
	}
}

// PolyVec (k = 3) operations
polyvec_ntt :: proc "contextless" (r: ^PolyVec) {
	for i := 0; i < KYBER_K; i += 1 {
		poly_ntt(&r.vec[i])
	}
}

polyvec_invntt_tomont :: proc "contextless" (r: ^PolyVec) {
	for i := 0; i < KYBER_K; i += 1 {
		poly_invntt_tomont(&r.vec[i])
	}
}

polyvec_reduce :: proc "contextless" (r: ^PolyVec) {
	for i := 0; i < KYBER_K; i += 1 {
		poly_reduce(&r.vec[i])
	}
}

polyvec_add :: proc "contextless" (r: ^PolyVec, a: ^PolyVec, b: ^PolyVec) {
	for i := 0; i < KYBER_K; i += 1 {
		poly_add(&r.vec[i], &a.vec[i], &b.vec[i])
	}
}

polyvec_basemul_acc_montgomery :: proc "contextless" (r: ^Poly, a: ^PolyVec, b: ^PolyVec) {
	t: Poly
	poly_basemul_montgomery(r, &a.vec[0], &b.vec[0])
	for i := 1; i < KYBER_K; i += 1 {
		poly_basemul_montgomery(&t, &a.vec[i], &b.vec[i])
		poly_add(r, r, &t)
	}
	poly_reduce(r)
}

// Compress PolyVec with d_u = 10 bits (3 * 320 = 960 bytes)
polyvec_compress :: proc "contextless" (r: []u8, a: ^PolyVec) {
	t: [4]u16
	idx := 0
	for i := 0; i < KYBER_K; i += 1 {
		for j := 0; j < 64; j += 1 {
			for k := 0; k < 4; k += 1 {
				u := i32(a.vec[i].coeffs[4 * j + k])
				u += (u >> 31) & KYBER_Q
				d0 := u64(u) << 10
				d0 += 1665
				d0 *= 1290167
				d0 >>= 32
				t[k] = u16(d0 & 0x3FF)
			}
			r[idx + 0] = u8(t[0])
			r[idx + 1] = u8((t[0] >> 8) | (t[1] << 2))
			r[idx + 2] = u8((t[1] >> 6) | (t[2] << 4))
			r[idx + 3] = u8((t[2] >> 4) | (t[3] << 6))
			r[idx + 4] = u8(t[3] >> 2)
			idx += 5
		}
	}
}

polyvec_decompress :: proc "contextless" (r: ^PolyVec, a: []u8) {
	t: [4]u16
	idx := 0
	for i := 0; i < KYBER_K; i += 1 {
		for j := 0; j < 64; j += 1 {
			b0 := u16(a[idx + 0])
			b1 := u16(a[idx + 1])
			b2 := u16(a[idx + 2])
			b3 := u16(a[idx + 3])
			b4 := u16(a[idx + 4])
			idx += 5
			t[0] = (b0 | (b1 << 8)) & 0x3FF
			t[1] = ((b1 >> 2) | (b2 << 6)) & 0x3FF
			t[2] = ((b2 >> 4) | (b3 << 4)) & 0x3FF
			t[3] = ((b3 >> 6) | (b4 << 2)) & 0x3FF
			for k := 0; k < 4; k += 1 {
				r.vec[i].coeffs[4 * j + k] = i16((u32(t[k]) * KYBER_Q + 512) >> 10)
			}
		}
	}
}

polyvec_tobytes :: proc "contextless" (r: []u8, a: ^PolyVec) {
	for i := 0; i < KYBER_K; i += 1 {
		poly_tobytes(r[i * 384 : (i + 1) * 384], &a.vec[i])
	}
}

polyvec_frombytes :: proc "contextless" (r: ^PolyVec, a: []u8) -> bool {
	ok := true
	for i := 0; i < KYBER_K; i += 1 {
		if !poly_frombytes(&r.vec[i], a[i * 384 : (i + 1) * 384]) {
			ok = false
		}
	}
	return ok
}

// Rejection sampling of uniform NTT coefficients in [0, Q-1] from SHAKE128 stream
rej_uniform :: proc "contextless" (r: []i16, buf: []u8) -> int {
	ctr := 0
	pos := 0
	for ctr < len(r) && pos + 3 <= len(buf) {
		val0 := u16(buf[pos + 0]) | ((u16(buf[pos + 1]) & 0x0F) << 8)
		val1 := (u16(buf[pos + 1]) >> 4) | (u16(buf[pos + 2]) << 4)
		pos += 3
		if val0 < KYBER_Q {
			r[ctr] = i16(val0)
			ctr += 1
		}
		if ctr < len(r) && val1 < KYBER_Q {
			r[ctr] = i16(val1)
			ctr += 1
		}
	}
	return ctr
}

// Expand 3x3 matrix A (or A^T if transposed) in NTT domain from 32-byte seed rho
gen_matrix :: proc "contextless" (a: ^[KYBER_K]PolyVec, seed: []u8, transposed: bool) {
	GEN_NBLOCKS :: 3 // 3 * 168 = 504 bytes
	buf: [GEN_NBLOCKS * SHAKE128_RATE + 2]u8
	st: KeccakState

	for i := 0; i < KYBER_K; i += 1 {
		for j := 0; j < KYBER_K; j += 1 {
			if transposed {
				xof_absorb(&st, seed, u8(i), u8(j))
			} else {
				xof_absorb(&st, seed, u8(j), u8(i))
			}
			xof_squeezeblocks(&st, buf[:], GEN_NBLOCKS)
			buflen := GEN_NBLOCKS * SHAKE128_RATE
			ctr := rej_uniform(a[i].vec[j].coeffs[:], buf[:buflen])

			for ctr < KYBER_N {
				off := buflen % 3
				for k := 0; k < off; k += 1 {
					buf[k] = buf[buflen - off + k]
				}
				xof_squeezeblocks(&st, buf[off:], 1)
				buflen = off + SHAKE128_RATE
				ctr += rej_uniform(a[i].vec[j].coeffs[ctr:], buf[:buflen])
			}
		}
	}
}
