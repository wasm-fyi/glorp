package main

import "core:simd"
import "base:intrinsics"

u8x16 :: #simd[16]u8

// Applies RFC 6455 4-byte XOR mask/unmask at 16 bytes per cycle using v128.xor.
ws_xor_mask_simd :: proc "contextless" (dst, src: []u8, mask: [4]u8) {
	n := len(src)
	if n == 0 {
		return
	}
	rep := u8x16{
		mask[0], mask[1], mask[2], mask[3],
		mask[0], mask[1], mask[2], mask[3],
		mask[0], mask[1], mask[2], mask[3],
		mask[0], mask[1], mask[2], mask[3],
	}

	i := 0
	for i + 16 <= n {
		v := intrinsics.unaligned_load((^u8x16)(&src[i]))
		x := v ~ rep
		intrinsics.unaligned_store((^u8x16)(&dst[i]), x)
		i += 16
	}
	for i < n {
		dst[i] = src[i] ~ mask[i & 3]
		i += 1
	}
}

// Strict RFC 3629 UTF-8 validator with 16-byte SIMD ASCII fast-path.
ws_validate_utf8_simd :: proc "contextless" (data: []u8) -> bool {
	n := len(data)
	i := 0
	for i < n {
		// Fast-path skip 16 pure-ASCII bytes at a time
		if i + 16 <= n && data[i] < 0x80 {
			v := intrinsics.unaligned_load((^u8x16)(&data[i]))
			hi := simd.reduce_or(v)
			if (hi & 0x80) == 0 {
				i += 16
				continue
			}
		}

		b0 := data[i]
		if b0 < 0x80 {
			i += 1
			continue
		}
		if b0 >= 0xC2 && b0 <= 0xDF {
			if i + 1 >= n { return false }
			b1 := data[i + 1]
			if (b1 & 0xC0) != 0x80 { return false }
			i += 2
		} else if b0 >= 0xE0 && b0 <= 0xEF {
			if i + 2 >= n { return false }
			b1 := data[i + 1]
			b2 := data[i + 2]
			if (b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80 { return false }
			if b0 == 0xE0 && b1 < 0xA0 { return false } // overlong
			if b0 == 0xED && b1 >= 0xA0 { return false } // UTF-16 surrogate
			i += 3
		} else if b0 >= 0xF0 && b0 <= 0xF4 {
			if i + 3 >= n { return false }
			b1 := data[i + 1]
			b2 := data[i + 2]
			b3 := data[i + 3]
			if (b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80 || (b3 & 0xC0) != 0x80 { return false }
			if b0 == 0xF0 && b1 < 0x90 { return false } // overlong
			if b0 == 0xF4 && b1 > 0x8F { return false } // > U+10FFFF
			i += 4
		} else {
			return false
		}
	}
	return true
}
