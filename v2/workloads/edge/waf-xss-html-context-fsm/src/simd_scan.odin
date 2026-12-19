package main

import "base:intrinsics"
import "core:simd"

U8x16 :: simd.u8x16

load_u8x16 :: #force_inline proc "contextless" (p: ^u8) -> U8x16 {
	return intrinsics.unaligned_load((^U8x16)(p))
}

store_u8x16 :: #force_inline proc "contextless" (p: ^u8, v: U8x16) {
	intrinsics.unaligned_store((^U8x16)(p), v)
}

// SIMD128 ASCII lowercase conversion in 16-byte lanes
ascii_tolower_simd :: proc "contextless" (dst: []u8, src: []u8) {
	n := len(src)
	if n > len(dst) {
		n = len(dst)
	}
	vA := U8x16('A')
	vZ := U8x16('Z')
	vDiff := U8x16(32)

	i := 0
	for i + 16 <= n {
		v := load_u8x16(&src[i])
		geA := simd.lanes_ge(v, vA)
		leZ := simd.lanes_le(v, vZ)
		is_upper := geA & leZ
		lowered := simd.select(is_upper, v + vDiff, v)
		store_u8x16(&dst[i], lowered)
		i += 16
	}
	for i < n {
		c := src[i]
		if c >= 'A' && c <= 'Z' {
			c += 32
		}
		dst[i] = c
		i += 1
	}
}

// SIMD128 scan for '<', '&', or NUL in HTML Data context
find_next_data_delim :: proc "contextless" (buf: []u8, start: int) -> int {
	n := len(buf)
	vLT := U8x16('<')
	vAmp := U8x16('&')
	vZero := U8x16(0)

	i := start
	for i + 16 <= n {
		v := load_u8x16(&buf[i])
		hit := simd.lanes_eq(v, vLT) | simd.lanes_eq(v, vAmp) | simd.lanes_eq(v, vZero)
		mask := transmute(u16)simd.extract_msbs(hit)
		if mask != 0 {
			return i + int(intrinsics.count_trailing_zeros(mask))
		}
		i += 16
	}
	for i < n {
		c := buf[i]
		if c == '<' || c == '&' || c == 0 {
			return i
		}
		i += 1
	}
	return n
}

// SIMD128 scan for quote char, '&', or NUL inside quoted attribute values
find_next_attr_delim :: proc "contextless" (buf: []u8, start: int, quote: u8) -> int {
	n := len(buf)
	vQ := U8x16(quote)
	vAmp := U8x16('&')
	vZero := U8x16(0)

	i := start
	for i + 16 <= n {
		v := load_u8x16(&buf[i])
		hit := simd.lanes_eq(v, vQ) | simd.lanes_eq(v, vAmp) | simd.lanes_eq(v, vZero)
		mask := transmute(u16)simd.extract_msbs(hit)
		if mask != 0 {
			return i + int(intrinsics.count_trailing_zeros(mask))
		}
		i += 16
	}
	for i < n {
		c := buf[i]
		if c == quote || c == '&' || c == 0 {
			return i
		}
		i += 1
	}
	return n
}

// SIMD128 ASCII equality check for short keywords
simd_memeq :: proc "contextless" (a: []u8, b: []u8) -> bool {
	if len(a) != len(b) {
		return false
	}
	n := len(a)
	i := 0
	for i + 16 <= n {
		va := load_u8x16(&a[i])
		vb := load_u8x16(&b[i])
		eq := simd.lanes_eq(va, vb)
		mask := transmute(u16)simd.extract_msbs(eq)
		if mask != 0xFFFF {
			return false
		}
		i += 16
	}
	for i < n {
		if a[i] != b[i] {
			return false
		}
		i += 1
	}
	return true
}
