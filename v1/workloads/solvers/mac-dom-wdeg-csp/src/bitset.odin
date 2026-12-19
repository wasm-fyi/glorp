package main

popcnt64 :: proc "contextless" (x: u64) -> int {
	v := x
	v = v - ((v >> 1) & 0x5555555555555555)
	v = (v & 0x3333333333333333) + ((v >> 2) & 0x3333333333333333)
	v = (v + (v >> 4)) & 0x0f0f0f0f0f0f0f0f
	return int((v * 0x0101010101010101) >> 56)
}

ctz64 :: proc "contextless" (x: u64) -> int {
	if x == 0 {
		return 64
	}
	return popcnt64((x & (~x + 1)) - 1)
}

dom_range_mask :: proc "contextless" (size: int) -> u64 {
	if size <= 0 {
		return 0
	}
	if size >= 64 {
		return ~u64(0)
	}
	return (u64(1) << uint(size)) - 1
}

dom_test :: proc "contextless" (mask: u64, val: int) -> bool {
	return (mask & (u64(1) << uint(val))) != 0
}

dom_clear :: proc "contextless" (mask: u64, val: int) -> u64 {
	return mask & ~(u64(1) << uint(val))
}

TrailEntry :: struct {
	var_idx: i32,
	old_dom: u64,
}
