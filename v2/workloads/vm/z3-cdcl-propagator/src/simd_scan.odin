package main

import "base:intrinsics"
import "core:simd"

U8x16 :: #simd[16]u8
I8x16 :: #simd[16]i8
I32x4 :: #simd[4]i32
U32x4 :: #simd[4]u32
F64x2 :: #simd[2]f64

// SIMD128 watched-literal replacement scanner for clauses with >= 4 trailing literals.
// Scans 4 literals per step using #simd[4]i32 lane comparisons + phase table lookup,
// returning the index k (>= 2) of the first non-false literal, or -1 if all are false.
simd_find_replacement_lit :: proc "contextless" (s: ^Solver, lits: []i32) -> i32 {
	n := i32(len(lits))
	if n <= 2 {
		return -1
	}

	s.stats.simd_scans += 1
	neg_one := I32x4{-1, -1, -1, -1}
	i: i32 = 2

	for i + 4 <= n {
		l0 := lits[i]
		l1 := lits[i + 1]
		l2 := lits[i + 2]
		l3 := lits[i + 3]

		// Compute effective literal value in 4 lanes: unassigned -> -1, else (assigns[v] ^ sign)
		a0 := s.assigns[l0 >> 1]
		a1 := s.assigns[l1 >> 1]
		a2 := s.assigns[l2 >> 1]
		a3 := s.assigns[l3 >> 1]

		v0 := a0 < 0 ? i32(-1) : i32(a0 ~ i8(l0 & 1))
		v1 := a1 < 0 ? i32(-1) : i32(a1 ~ i8(l1 & 1))
		v2 := a2 < 0 ? i32(-1) : i32(a2 ~ i8(l2 & 1))
		v3 := a3 < 0 ? i32(-1) : i32(a3 ~ i8(l3 & 1))

		vec := I32x4{v0, v1, v2, v3}
		// Non-false means v != 0 (i.e., either 1=True or -1=Unassigned)
		nonfalse_mask := simd.lanes_ne(vec, I32x4{0, 0, 0, 0})
		is_unassigned := simd.lanes_eq(vec, neg_one)
		combined := nonfalse_mask | is_unassigned
		if simd.reduce_or(combined) != 0 {
			lanes := simd.to_array(combined)
			for k in 0..<4 {
				if lanes[k] != 0 {
					return i + i32(k)
				}
			}
		}
		i += 4
	}

	for i < n {
		if lit_val(s, lits[i]) != VAL_FALSE {
			return i
		}
		i += 1
	}
	return -1
}

// SIMD128 phase-array & assignment checksum/snapshot scanner over 16 variables at a time.
simd_scan_phase_digest :: proc "contextless" (s: ^Solver) -> u64 {
	n := s.num_vars
	acc := U32x4{0x13572468, 0x24681357, 0x5a5a3c3c, 0x7e7e1919}
	i: i32 = 0
	for i + 16 <= n {
		va := intrinsics.unaligned_load((^I8x16)(&s.assigns[i]))
		vp := intrinsics.unaligned_load((^I8x16)(&s.saved_phase[i]))
		// Compare assigned vs saved_phase across 16 variables in parallel
		match := simd.lanes_eq(va, vp)
		m_arr := simd.to_array(match)
		p_arr := simd.to_array(vp)
		w0 := u32(u8(m_arr[0])) | (u32(u8(m_arr[1])) << 8) | (u32(u8(p_arr[2])) << 16) | (u32(u8(p_arr[3])) << 24)
		w1 := u32(u8(m_arr[4])) | (u32(u8(m_arr[5])) << 8) | (u32(u8(p_arr[6])) << 16) | (u32(u8(p_arr[7])) << 24)
		w2 := u32(u8(m_arr[8])) | (u32(u8(m_arr[9])) << 8) | (u32(u8(p_arr[10])) << 16) | (u32(u8(p_arr[11])) << 24)
		w3 := u32(u8(m_arr[12])) | (u32(u8(m_arr[13])) << 8) | (u32(u8(p_arr[14])) << 16) | (u32(u8(p_arr[15])) << 24)
		acc = (acc ~ U32x4{w0, w1, w2, w3}) * U32x4{16777619, 2246822519, 3266489917, 668265263}
		i += 16
	}
	res := simd.to_array(acc)
	h := u64(res[0]) | (u64(res[1]) << 32)
	h ~= (u64(res[2]) << 17) | (u64(res[3]) << 41)
	for i < n {
		h = (h ~ u64(u8(s.assigns[i])) ~ (u64(u8(s.saved_phase[i])) << 8)) * 1099511628211
		i += 1
	}
	return h
}

// Rescales VSIDS float64 activities using SIMD128 f64x2 and quantizes top scores
// using saturating float-to-int conversions (emit i32.trunc_sat_f64_s / i32.trunc_sat_f64_u).
simd_rescale_and_quantize_vsids :: proc "contextless" (s: ^Solver) -> u32 {
	scale := F64x2{1e-100, 1e-100}
	n := s.num_vars
	i: i32 = 0
	for i + 2 <= n {
		v := intrinsics.unaligned_load((^F64x2)(&s.activity[i]))
		scaled := simd.to_array(v * scale)
		s.activity[i] = scaled[0]
		s.activity[i + 1] = scaled[1]
		i += 2
	}
	for i < n {
		s.activity[i] *= 1e-100
		i += 1
	}
	s.var_inc *= 1e-100

	// Quantize EMA and max activity with saturating float-to-int conversions
	ema_ratio := (s.lbd_ema_slow > 1e-9) ? (s.lbd_ema_fast / s.lbd_ema_slow) * 1000.0 : 0.0
	q_ema := i32(ema_ratio)
	q_inc := u32(s.var_inc * 1024.0)
	return u32(q_ema) ~ q_inc
}
