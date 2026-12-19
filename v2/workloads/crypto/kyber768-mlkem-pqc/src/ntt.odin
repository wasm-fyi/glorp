package main

import "core:simd"

KYBER_N :: 256
KYBER_Q :: 3329
KYBER_K :: 3
KYBER_QINV :: -3327 // q^-1 mod 2^16
KYBER_MONT_F :: 1441 // 2^32 / 128 mod q
KYBER_MONT_R2 :: 1353 // 2^32 mod q
KYBER_BARRETT_V :: 20159 // round(2^26 / q)

I16x8 :: #simd[8]i16
I32x4 :: #simd[4]i32

@(rodata)
KYBER_ZETAS := [128]i16{
	-1044, -758, -359, -1517, 1493, 1422, 287, 202,
	-171, 622, 1577, 182, 962, -1202, -1474, 1468,
	573, -1325, 264, 383, -829, 1458, -1602, -130,
	-681, 1017, 732, 608, -1542, 411, -205, -1571,
	1223, 652, -552, 1015, -1293, 1491, -282, -1544,
	516, -8, -320, -666, -1618, -1162, 126, 1469,
	-853, -90, -271, 830, 107, -1421, -247, -951,
	-398, 961, -1508, -725, 448, -1065, 677, -1275,
	-1103, 430, 555, 843, -1251, 871, 1550, 105,
	422, 587, 177, -235, -291, -460, 1574, 1653,
	-246, 778, 1159, -147, -777, 1483, -602, 1119,
	-1590, 644, -872, 349, 418, 329, -156, -75,
	817, 1097, 603, 610, 1322, -1285, -1465, 384,
	-1215, -136, 1218, -1335, -874, 220, -1187, -1659,
	-1185, -1530, -1278, 794, -1510, -854, -870, 478,
	-108, -308, 996, 991, 958, -1460, 1522, 1628,
}

montgomery_reduce :: #force_inline proc "contextless" (a: i32) -> i16 {
	t := i16(a) * i16(KYBER_QINV)
	r := (a - i32(t) * i32(KYBER_Q)) >> 16
	return i16(r)
}

barrett_reduce :: #force_inline proc "contextless" (a: i16) -> i16 {
	t := (i32(KYBER_BARRETT_V) * i32(a) + (1 << 25)) >> 26
	return a - i16(t * KYBER_Q)
}

fqmul :: #force_inline proc "contextless" (a: i16, b: i16) -> i16 {
	return montgomery_reduce(i32(a) * i32(b))
}

// SIMD128 8-lane load/store for i16 polynomial coefficients
load_i16x8 :: #force_inline proc "contextless" (p: ^[256]i16, idx: int) -> I16x8 {
	return I16x8{
		p[idx + 0], p[idx + 1], p[idx + 2], p[idx + 3],
		p[idx + 4], p[idx + 5], p[idx + 6], p[idx + 7],
	}
}

store_i16x8 :: #force_inline proc "contextless" (p: ^[256]i16, idx: int, v: I16x8) {
	arr := simd.to_array(v)
	p[idx + 0] = arr[0]
	p[idx + 1] = arr[1]
	p[idx + 2] = arr[2]
	p[idx + 3] = arr[3]
	p[idx + 4] = arr[4]
	p[idx + 5] = arr[5]
	p[idx + 6] = arr[6]
	p[idx + 7] = arr[7]
}

// SIMD128 8-lane Montgomery multiply by scalar zeta using two I32x4 products
fqmul_8x_scalar :: #force_inline proc "contextless" (v: I16x8, zeta: i16) -> I16x8 {
	arr := simd.to_array(v)
	z4 := I32x4{i32(zeta), i32(zeta), i32(zeta), i32(zeta)}
	q4 := I32x4{KYBER_Q, KYBER_Q, KYBER_Q, KYBER_Q}
	qinv8 := I16x8{KYBER_QINV, KYBER_QINV, KYBER_QINV, KYBER_QINV, KYBER_QINV, KYBER_QINV, KYBER_QINV, KYBER_QINV}
	z8 := I16x8{zeta, zeta, zeta, zeta, zeta, zeta, zeta, zeta}

	lo := I32x4{i32(arr[0]), i32(arr[1]), i32(arr[2]), i32(arr[3])} * z4
	hi := I32x4{i32(arr[4]), i32(arr[5]), i32(arr[6]), i32(arr[7])} * z4

	// Low 16 bits of (v * zeta) * QINV computed in 8-wide i16x8.mul!
	t8 := (v * z8) * qinv8
	tarr := simd.to_array(t8)

	tlo := I32x4{i32(tarr[0]), i32(tarr[1]), i32(tarr[2]), i32(tarr[3])}
	thi := I32x4{i32(tarr[4]), i32(tarr[5]), i32(tarr[6]), i32(tarr[7])}

	rlo := simd.to_array(simd.shr(lo - tlo * q4, #simd[4]u32{16, 16, 16, 16}))
	rhi := simd.to_array(simd.shr(hi - thi * q4, #simd[4]u32{16, 16, 16, 16}))

	return I16x8{
		i16(rlo[0]), i16(rlo[1]), i16(rlo[2]), i16(rlo[3]),
		i16(rhi[0]), i16(rhi[1]), i16(rhi[2]), i16(rhi[3]),
	}
}

// SIMD128 8-lane Barrett reduction
barrett_reduce_8x :: #force_inline proc "contextless" (v: I16x8) -> I16x8 {
	arr := simd.to_array(v)
	v4 := I32x4{KYBER_BARRETT_V, KYBER_BARRETT_V, KYBER_BARRETT_V, KYBER_BARRETT_V}
	bias4 := I32x4{1 << 25, 1 << 25, 1 << 25, 1 << 25}
	q8 := I16x8{KYBER_Q, KYBER_Q, KYBER_Q, KYBER_Q, KYBER_Q, KYBER_Q, KYBER_Q, KYBER_Q}

	lo := simd.to_array(simd.shr(I32x4{i32(arr[0]), i32(arr[1]), i32(arr[2]), i32(arr[3])} * v4 + bias4, #simd[4]u32{26, 26, 26, 26}))
	hi := simd.to_array(simd.shr(I32x4{i32(arr[4]), i32(arr[5]), i32(arr[6]), i32(arr[7])} * v4 + bias4, #simd[4]u32{26, 26, 26, 26}))
	t8 := I16x8{
		i16(lo[0]), i16(lo[1]), i16(lo[2]), i16(lo[3]),
		i16(hi[0]), i16(hi[1]), i16(hi[2]), i16(hi[3]),
	}
	return v - t8 * q8
}

// Cooley-Tukey Forward NTT with SIMD128 vectorized layers (len = 128..8)
ntt_forward :: proc "contextless" (r: ^[256]i16) {
	k := 1
	// Vectorized 8-wide SIMD128 layers: len = 128, 64, 32, 16, 8
	for l := 128; l >= 8; l >>= 1 {
		for start := 0; start < 256; start += 2 * l {
			zeta := KYBER_ZETAS[k]
			k += 1
			for j := start; j < start + l; j += 8 {
				u := load_i16x8(r, j)
				v := load_i16x8(r, j + l)
				t := fqmul_8x_scalar(v, zeta)
				store_i16x8(r, j + l, u - t)
				store_i16x8(r, j, u + t)
			}
		}
	}
	// Remaining layers: len = 4, 2
	for l := 4; l >= 2; l >>= 1 {
		for start := 0; start < 256; start += 2 * l {
			zeta := KYBER_ZETAS[k]
			k += 1
			for j := start; j < start + l; j += 1 {
				t := fqmul(zeta, r[j + l])
				r[j + l] = r[j] - t
				r[j] = r[j] + t
			}
		}
	}
}

// Gentleman-Sande Inverse NTT (to Montgomery domain) with SIMD128 vectorized layers
ntt_inverse_tomont :: proc "contextless" (r: ^[256]i16) {
	k := 127
	// Scalar layers: len = 2, 4
	for l := 2; l <= 4; l <<= 1 {
		for start := 0; start < 256; start += 2 * l {
			zeta := KYBER_ZETAS[k]
			k -= 1
			for j := start; j < start + l; j += 1 {
				t := r[j]
				r[j] = barrett_reduce(t + r[j + l])
				r[j + l] = r[j + l] - t
				r[j + l] = fqmul(zeta, r[j + l])
			}
		}
	}
	// Vectorized 8-wide SIMD128 layers: len = 8, 16, 32, 64, 128
	for l := 8; l <= 128; l <<= 1 {
		for start := 0; start < 256; start += 2 * l {
			zeta := KYBER_ZETAS[k]
			k -= 1
			for j := start; j < start + l; j += 8 {
				u := load_i16x8(r, j)
				v := load_i16x8(r, j + l)
				store_i16x8(r, j, barrett_reduce_8x(u + v))
				store_i16x8(r, j + l, fqmul_8x_scalar(v - u, zeta))
			}
		}
	}
	// Final SIMD128 scaling by F = R^2 / 128 mod Q
	for j := 0; j < 256; j += 8 {
		u := load_i16x8(r, j)
		store_i16x8(r, j, fqmul_8x_scalar(u, KYBER_MONT_F))
	}
}

// Degree-2 base multiplication in NTT domain: r = a * b mod (X^2 - zeta)
basemul :: #force_inline proc "contextless" (r: ^[256]i16, idx: int, a: ^[256]i16, b: ^[256]i16, zeta: i16) {
	r[idx + 0] = fqmul(a[idx + 1], b[idx + 1])
	r[idx + 0] = fqmul(r[idx + 0], zeta)
	r[idx + 0] += fqmul(a[idx + 0], b[idx + 0])
	r[idx + 1] = fqmul(a[idx + 0], b[idx + 1])
	r[idx + 1] += fqmul(a[idx + 1], b[idx + 0])
}
