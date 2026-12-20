package main

Bitmask_Encoding :: struct {
	n:     u32,
	immr:  u32,
	imms:  u32,
	valid: bool,
}

@(private)
rotr_size :: proc "contextless" (val: u64, rot: u32, size: u32) -> u64 {
	mask := size == 64 ? ~u64(0) : ((u64(1) << size) - 1)
	v := val & mask
	r := rot % size
	if r == 0 do return v
	return ((v >> r) | (v << (size - r))) & mask
}

@(private)
rotl_size :: proc "contextless" (val: u64, rot: u32, size: u32) -> u64 {
	mask := size == 64 ? ~u64(0) : ((u64(1) << size) - 1)
	v := val & mask
	r := rot % size
	if r == 0 do return v
	return ((v << r) | (v >> (size - r))) & mask
}

// Encodes an AArch64 logical immediate into (N, immr, imms) per ARMv8 EncodeBitMasks.
encode_bitmask :: proc "contextless" (imm_in: u64, reg_size: u32) -> Bitmask_Encoding {
	if reg_size != 32 && reg_size != 64 {
		return Bitmask_Encoding{valid = false}
	}
	reg_mask := reg_size == 64 ? ~u64(0) : u64(0xFFFFFFFF)
	imm := imm_in & reg_mask
	if imm == 0 || imm == reg_mask {
		return Bitmask_Encoding{valid = false}
	}

	// Find smallest repeating element period in {2, 4, 8, 16, 32, 64}
	size: u32 = reg_size
	for s: u32 = 2; s < reg_size; s *= 2 {
		if rotl_size(imm, s, reg_size) == imm {
			size = s
			break
		}
	}

	elem_mask := size == 64 ? ~u64(0) : ((u64(1) << size) - 1)
	elem := imm & elem_mask

	// Find rotation R such that ROL(elem, R, size) is a contiguous mask (2^k - 1)
	// with bit 0 = 1 and highest bit = 0.
	found := false
	rot_r: u32 = 0
	ones: u32 = 0

	// Check transitions from 0->1 (trailing zeros after rotation)
	// If elem has a single contiguous run of 1s modulo `size`, then
	// rotating left by R puts the start of the 1-run at bit 0.
	for r: u32 = 0; r < size; r += 1 {
		cand := rotl_size(elem, r, size)
		if (cand & 1) == 1 && (cand & (cand + 1)) == 0 {
			// Count 1s in cand
			c := cand
			cnt: u32 = 0
			for c != 0 {
				cnt += 1
				c >>= 1
			}
			if cnt > 0 && cnt < size {
				found = true
				rot_r = r
				ones = cnt
				break
			}
		}
	}

	if !found {
		return Bitmask_Encoding{valid = false}
	}

	s_val := ones - 1
	n_bit: u32 = size == 64 ? 1 : 0
	imms: u32
	if size == 64 {
		imms = s_val & 0x3f
	} else {
		imms = ((~((size << 1) - 1)) & 0x3f) | s_val
	}

	return Bitmask_Encoding{
		n     = n_bit,
		immr  = rot_r & 0x3f,
		imms  = imms,
		valid = true,
	}
}

// Decodes (N, immr, imms) back to the 32/64-bit mask per ARMv8 DecodeBitMasks.
decode_bitmask :: proc "contextless" (n: u32, immr: u32, imms: u32, reg_size: u32) -> (u64, bool) {
	if (n & 1) == 1 && reg_size == 32 do return 0, false

	// HighestSetBit((N << 6) | (~imms & 0x3f))
	combined := ((n & 1) << 6) | ((~imms) & 0x3f)
	if combined == 0 do return 0, false

	len: u32 = 0
	tmp := combined
	for tmp > 1 {
		tmp >>= 1
		len += 1
	}
	if len < 1 || (u32(1) << len) > reg_size {
		return 0, false
	}

	esize := u32(1) << len
	levels := esize - 1
	s := imms & levels
	r := immr & levels
	if s == levels do return 0, false // all-ones reserved

	welem := (s + 1) == 64 ? ~u64(0) : ((u64(1) << (s + 1)) - 1)
	wmask := rotr_size(welem, r, esize)

	// Replicate esize element across reg_size bits
	res: u64 = 0
	for shift: u32 = 0; shift < reg_size; shift += esize {
		res |= wmask << shift
	}
	return res, true
}
