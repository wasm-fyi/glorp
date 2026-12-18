package main

BV_WORDS :: 4 // 256 bits per bitvector

BitVec :: struct {
	w: [BV_WORDS]u64,
}

bv_zero :: proc "contextless" (b: ^BitVec) {
	for i in 0 ..< BV_WORDS {
		b.w[i] = 0
	}
}

bv_copy :: proc "contextless" (dst, src: ^BitVec) {
	for i in 0 ..< BV_WORDS {
		dst.w[i] = src.w[i]
	}
}

bv_set :: #force_inline proc "contextless" (b: ^BitVec, bit: int) {
	idx := bit >> 6
	if idx >= 0 && idx < BV_WORDS {
		b.w[idx] |= u64(1) << u64(bit & 63)
	}
}

bv_clear :: #force_inline proc "contextless" (b: ^BitVec, bit: int) {
	idx := bit >> 6
	if idx >= 0 && idx < BV_WORDS {
		b.w[idx] &= ~(u64(1) << u64(bit & 63))
	}
}

bv_test :: #force_inline proc "contextless" (b: ^BitVec, bit: int) -> bool {
	idx := bit >> 6
	if idx < 0 || idx >= BV_WORDS {
		return false
	}
	return (b.w[idx] & (u64(1) << u64(bit & 63))) != 0
}

bv_or_into :: #force_inline proc "contextless" (dst, src: ^BitVec) {
	for i in 0 ..< BV_WORDS {
		dst.w[i] |= src.w[i]
	}
}

bv_and_not_into :: #force_inline proc "contextless" (dst, a, b: ^BitVec) {
	for i in 0 ..< BV_WORDS {
		dst.w[i] = a.w[i] & ~b.w[i]
	}
}

bv_transfer :: #force_inline proc "contextless" (out, gen, in_bv, kill: ^BitVec) -> bool {
	changed := false
	for i in 0 ..< BV_WORDS {
		nv := gen.w[i] | (in_bv.w[i] & ~kill.w[i])
		if nv != out.w[i] {
			out.w[i] = nv
			changed = true
		}
	}
	return changed
}

bv_eq :: #force_inline proc "contextless" (a, b: ^BitVec) -> bool {
	for i in 0 ..< BV_WORDS {
		if a.w[i] != b.w[i] {
			return false
		}
	}
	return true
}

bv_popcount :: #force_inline proc "contextless" (b: ^BitVec) -> u32 {
	total: u32 = 0
	for i in 0 ..< BV_WORDS {
		x := b.w[i]
		for x != 0 {
			x &= x - 1
			total += 1
		}
	}
	return total
}
