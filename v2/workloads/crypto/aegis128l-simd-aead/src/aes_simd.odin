package main

import "core:simd"

u8x16 :: simd.u8x16
i8x16 :: simd.i8x16

// GF((2^4)^2) isomorphism & i8x16.swizzle tables for constant-time SIMD128 AES S-box.
IPT_LO :: u8x16{0, 1, 44, 45, 77, 76, 97, 96, 71, 70, 107, 106, 10, 11, 38, 39}
IPT_HI :: u8x16{0, 54, 221, 235, 62, 8, 227, 213, 231, 209, 58, 12, 217, 239, 4, 50}
OPT_LO :: u8x16{0, 31, 178, 173, 171, 180, 25, 6, 54, 41, 132, 155, 157, 130, 47, 48}
OPT_HI :: u8x16{0, 75, 163, 232, 254, 181, 93, 22, 212, 159, 119, 60, 42, 97, 137, 194}
LOG16  :: u8x16{64, 0, 1, 4, 2, 8, 5, 10, 3, 14, 9, 7, 6, 13, 11, 12}
EXP16  :: u8x16{1, 2, 4, 8, 3, 6, 12, 11, 5, 10, 7, 14, 15, 13, 9, 0}
INV_LOG :: u8x16{64, 0, 14, 11, 13, 7, 10, 5, 12, 1, 6, 8, 9, 2, 4, 3}
SQ_NU  :: u8x16{0, 9, 2, 11, 8, 1, 10, 3, 6, 15, 4, 13, 14, 7, 12, 5}

gf16_mul_from_logs :: #force_inline proc "contextless" (la, lb: u8x16) -> u8x16 {
	sum := la + lb
	lo := simd.runtime_swizzle(EXP16, sum)
	hi := simd.runtime_swizzle(EXP16, sum - u8x16(15))
	return lo | hi
}

// Constant-time branchless AES SubBytes across all 16 lanes using Wasm i8x16.swizzle.
aes_sub_bytes_simd :: proc "contextless" (x: u8x16) -> u8x16 {
	lo_nib := x & u8x16(0x0F)
	hi_nib := simd.shr(x, 4)

	t := simd.runtime_swizzle(IPT_LO, lo_nib) ~ simd.runtime_swizzle(IPT_HI, hi_nib)
	l := t & u8x16(0x0F)
	h := simd.shr(t, 4)
	hl := h ~ l

	ll := simd.runtime_swizzle(LOG16, l)
	lhl := simd.runtime_swizzle(LOG16, hl)
	lh := simd.runtime_swizzle(LOG16, h)

	norm := simd.runtime_swizzle(SQ_NU, h) ~ gf16_mul_from_logs(ll, lhl)
	l_inv := simd.runtime_swizzle(INV_LOG, norm)

	h_out := gf16_mul_from_logs(lh, l_inv)
	l_out := gf16_mul_from_logs(lhl, l_inv)

	return simd.runtime_swizzle(OPT_LO, l_out) ~ simd.runtime_swizzle(OPT_HI, h_out) ~ u8x16(0x63)
}

aes_xtime_simd :: #force_inline proc "contextless" (s: u8x16) -> u8x16 {
	hi_mask := simd.lanes_lt(transmute(i8x16)s, i8x16{})
	return (s + s) ~ (hi_mask & u8x16(0x1B))
}

// Full single AES encryption round: SubBytes -> ShiftRows -> MixColumns -> AddRoundKey.
aes_round_simd :: proc "contextless" (state, round_key: u8x16) -> u8x16 {
	sb := aes_sub_bytes_simd(state)
	// ShiftRows permutation
	sr := simd.swizzle(sb, 0, 5, 10, 15, 4, 9, 14, 3, 8, 13, 2, 7, 12, 1, 6, 11)
	// MixColumns across 4 columns simultaneously
	x2 := aes_xtime_simd(sr)
	r1 := simd.swizzle(sr, 1, 2, 3, 0, 5, 6, 7, 4, 9, 10, 11, 8, 13, 14, 15, 12)
	r2 := simd.swizzle(sr, 2, 3, 0, 1, 6, 7, 4, 5, 10, 11, 8, 9, 14, 15, 12, 13)
	r3 := simd.swizzle(sr, 3, 0, 1, 2, 7, 4, 5, 6, 11, 8, 9, 10, 15, 12, 13, 14)
	r1_x2 := simd.swizzle(x2, 1, 2, 3, 0, 5, 6, 7, 4, 9, 10, 11, 8, 13, 14, 15, 12)
	mc := x2 ~ r1_x2 ~ r1 ~ r2 ~ r3
	return mc ~ round_key
}
