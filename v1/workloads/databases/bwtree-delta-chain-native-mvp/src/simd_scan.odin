package main

import "core:simd"

// Vectorized 2-lane i64 comparison over sorted base-node key arrays.
// Returns index of `target` if found, or `-1` if absent.
simd_find_i64 :: proc "contextless" (keys: [^]i64, count: int, target: i64) -> (int, bool) {
	tvec := #simd[2]i64{target, target}
	i := 0
	for i + 2 <= count {
		kvec := #simd[2]i64{keys[i], keys[i + 1]}
		eq := simd.lanes_eq(kvec, tvec)
		mask := transmute(u8)simd.extract_msbs(eq)
		if mask != 0 {
			if (mask & 1) != 0 {
				return i, true
			}
			return i + 1, true
		}
		if keys[i + 1] > target {
			return -1, false
		}
		i += 2
	}
	if i < count && keys[i] == target {
		return i, true
	}
	return -1, false
}

// Vectorized 4-lane i32 tag/digest mixer for delta consolidation verification.
simd_hash_keys_4 :: proc "contextless" (a, b, c, d: i32) -> u64 {
	v1 := #simd[4]i32{a, b, c, d}
	v2 := #simd[4]i32{d ~ 0x1357, a + 29, b * 5, c - 17}
	v3 := (v1 + v2) ~ #simd[4]i32{0x2468, 0x369c, 0x48bf, 0x5ad1}
	arr := transmute([4]u32)v3
	lo := u64(arr[0]) | (u64(arr[1]) << 32)
	hi := u64(arr[2]) | (u64(arr[3]) << 32)
	return (lo * 0x9e3779b97f4a7c15) ~ (hi * 0xbf58476d1ce4e5b9)
}
