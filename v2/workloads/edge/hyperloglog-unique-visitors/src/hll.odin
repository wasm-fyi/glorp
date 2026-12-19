package main

import "core:simd"

HLL_P :: 14
HLL_M :: 1 << HLL_P // 16384
HLL_MASK :: HLL_M - 1
HLL_PACKED_BYTES :: (HLL_M * 6) / 8 // 12288 bytes
HLL_ALPHA_M :: 0.7213 / (1.0 + 1.079 / f64(HLL_M))
HLL_SMALL_THRESHOLD :: 11500.0 // HyperLogLog++ p=14 linear-counting threshold

U8x16 :: #simd[16]u8
F32x4 :: #simd[4]f32

PackedHLL :: struct {
	packed: [HLL_PACKED_BYTES]u8,
}

UnpackedHLL :: struct {
	regs: [HLL_M]u8,
}

// Representative HyperLogLog++ p=14 empirical bias curve points (raw_estimate, bias)
// Interpolated with k-NN (k=6 inverse-distance or piecewise linear) per Heule et al.
HLL_BIAS_LEN :: 24

BIAS_RAW := [HLL_BIAS_LEN]f64{
	11000.0, 11400.0, 11800.0, 12200.0, 12700.0, 13200.0,
	13800.0, 14500.0, 15200.0, 16000.0, 17000.0, 18200.0,
	19600.0, 21400.0, 23600.0, 26500.0, 30000.0, 35000.0,
	41000.0, 48000.0, 56000.0, 65000.0, 74000.0, 82000.0,
}

BIAS_VAL := [HLL_BIAS_LEN]f64{
	9364.0, 9105.0, 8820.0, 8510.0, 8140.0, 7760.0,
	7310.0, 6810.0, 6320.0, 5790.0, 5180.0, 4530.0,
	3860.0, 3140.0, 2450.0, 1790.0, 1230.0, 740.0,
	405.0,  195.0,  82.0,   28.0,   7.0,    0.0,
}

ln_f64 :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 {
		return 0.0
	}
	bits := transmute(u64)x
	exp := i64((bits >> 52) & 0x7FF) - 1023
	mant_bits := (bits & 0x000FFFFFFFFFFFFF) | 0x3FF0000000000000
	m := transmute(f64)mant_bits // in [1, 2)
	if m > 1.4142135623730951 {
		m *= 0.5
		exp += 1
	}
	t := (m - 1.0) / (m + 1.0)
	t2 := t * t
	sum := t
	term := t
	for k := 3; k <= 15; k += 2 {
		term *= t2
		sum += term / f64(k)
	}
	LN2 :: 0.6931471805599453
	return 2.0 * sum + f64(exp) * LN2
}

splitmix64 :: proc "contextless" (x_in: u64) -> u64 {
	z := x_in + 0x9e3779b97f4a7c15
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

clz64 :: proc "contextless" (x: u64) -> u8 {
	if x == 0 {
		return 64
	}
	n: u8 = 0
	v := x
	if (v & 0xFFFFFFFF00000000) == 0 { n += 32; v <<= 32 }
	if (v & 0xFFFF000000000000) == 0 { n += 16; v <<= 16 }
	if (v & 0xFF00000000000000) == 0 { n += 8;  v <<= 8 }
	if (v & 0xF000000000000000) == 0 { n += 4;  v <<= 4 }
	if (v & 0xC000000000000000) == 0 { n += 2;  v <<= 2 }
	if (v & 0x8000000000000000) == 0 { n += 1 }
	return n
}

packed_clear :: proc "contextless" (h: ^PackedHLL) {
	for i := 0; i < HLL_PACKED_BYTES; i += 1 {
		h.packed[i] = 0
	}
}

packed_get :: proc "contextless" (h: ^PackedHLL, idx: u32) -> u8 {
	bit_pos := idx * 6
	byte_idx := bit_pos >> 3
	bit_off := bit_pos & 7
	val := u16(h.packed[byte_idx])
	if bit_off > 2 {
		val |= u16(h.packed[byte_idx + 1]) << 8
	}
	return u8((val >> bit_off) & 0x3F)
}

packed_set :: proc "contextless" (h: ^PackedHLL, idx: u32, r: u8) {
	val := u16(r & 0x3F)
	bit_pos := idx * 6
	byte_idx := bit_pos >> 3
	bit_off := bit_pos & 7
	mask := u16(0x3F) << bit_off
	cur := u16(h.packed[byte_idx])
	if bit_off > 2 {
		cur |= u16(h.packed[byte_idx + 1]) << 8
	}
	nxt := (cur & ~mask) | ((val << bit_off) & mask)
	h.packed[byte_idx] = u8(nxt & 0xFF)
	if bit_off > 2 {
		h.packed[byte_idx + 1] = u8((nxt >> 8) & 0xFF)
	}
}

hll_add_hash :: proc "contextless" (h: ^PackedHLL, hash: u64) {
	idx := u32(hash & HLL_MASK)
	w := hash >> HLL_P
	// Leading zeros in remaining (64 - HLL_P = 50) bits, plus 1 -> in 1..51
	lz := clz64(w << HLL_P)
	rho := lz + 1
	if rho > 51 {
		rho = 51
	}
	cur := packed_get(h, idx)
	if rho > cur {
		packed_set(h, idx, rho)
	}
}

// Unpack 4 registers (24 bits = 3 bytes) per step into byte array
hll_unpack :: proc "contextless" (src: ^PackedHLL, dst: ^UnpackedHLL) {
	bi := 0
	for i := 0; i < HLL_M; i += 4 {
		b0 := u32(src.packed[bi])
		b1 := u32(src.packed[bi + 1])
		b2 := u32(src.packed[bi + 2])
		word := b0 | (b1 << 8) | (b2 << 16)
		dst.regs[i + 0] = u8(word & 0x3F)
		dst.regs[i + 1] = u8((word >> 6) & 0x3F)
		dst.regs[i + 2] = u8((word >> 12) & 0x3F)
		dst.regs[i + 3] = u8((word >> 18) & 0x3F)
		bi += 3
	}
}

hll_pack :: proc "contextless" (src: ^UnpackedHLL, dst: ^PackedHLL) {
	bi := 0
	for i := 0; i < HLL_M; i += 4 {
		r0 := u32(src.regs[i + 0] & 0x3F)
		r1 := u32(src.regs[i + 1] & 0x3F)
		r2 := u32(src.regs[i + 2] & 0x3F)
		r3 := u32(src.regs[i + 3] & 0x3F)
		word := r0 | (r1 << 6) | (r2 << 12) | (r3 << 18)
		dst.packed[bi + 0] = u8(word & 0xFF)
		dst.packed[bi + 1] = u8((word >> 8) & 0xFF)
		dst.packed[bi + 2] = u8((word >> 16) & 0xFF)
		bi += 3
	}
}

// SIMD 16-lane register max-merge: dst = max(dst, other)
hll_merge_simd :: proc "contextless" (dst: ^UnpackedHLL, other: ^UnpackedHLL) {
	for i := 0; i < HLL_M; i += 16 {
		va := (^U8x16)(&dst.regs[i])^
		vb := (^U8x16)(&other.regs[i])^
		(^U8x16)(&dst.regs[i])^ = simd.max(va, vb)
	}
}

estimate_bias :: proc "contextless" (e: f64) -> f64 {
	if e <= BIAS_RAW[0] {
		return BIAS_VAL[0]
	}
	if e >= BIAS_RAW[HLL_BIAS_LEN - 1] {
		return 0.0
	}
	for i := 0; i < HLL_BIAS_LEN - 1; i += 1 {
		x0 := BIAS_RAW[i]
		x1 := BIAS_RAW[i + 1]
		if e >= x0 && e <= x1 {
			t := (e - x0) / (x1 - x0)
			return BIAS_VAL[i] + t * (BIAS_VAL[i + 1] - BIAS_VAL[i])
		}
	}
	return 0.0
}

hll_count_unpacked :: proc "contextless" (u: ^UnpackedHLL) -> u64 {
	zeros: u32 = 0
	// SIMD 4-lane f32 accumulation for harmonic mean + scalar zero count
	sum_vec := F32x4{0.0, 0.0, 0.0, 0.0}
	for i := 0; i < HLL_M; i += 4 {
		r0 := u.regs[i + 0]
		r1 := u.regs[i + 1]
		r2 := u.regs[i + 2]
		r3 := u.regs[i + 3]
		if r0 == 0 { zeros += 1 }
		if r1 == 0 { zeros += 1 }
		if r2 == 0 { zeros += 1 }
		if r3 == 0 { zeros += 1 }
		p0 := transmute(f32)(u32(127 - u32(r0)) << 23)
		p1 := transmute(f32)(u32(127 - u32(r1)) << 23)
		p2 := transmute(f32)(u32(127 - u32(r2)) << 23)
		p3 := transmute(f32)(u32(127 - u32(r3)) << 23)
		sum_vec += F32x4{p0, p1, p2, p3}
	}
	arr := simd.to_array(sum_vec)
	sum := f64(arr[0]) + f64(arr[1]) + f64(arr[2]) + f64(arr[3])

	m_f := f64(HLL_M)
	raw_e := HLL_ALPHA_M * m_f * m_f / sum

	est: f64
	if raw_e <= 5.0 * m_f {
		est = raw_e - estimate_bias(raw_e)
	} else {
		est = raw_e
	}

	if zeros != 0 {
		lin := m_f * ln_f64(m_f / f64(zeros))
		if lin <= HLL_SMALL_THRESHOLD {
			est = lin
		}
	}

	if est < 0.0 {
		return 0
	}
	return u64(est + 0.5)
}
