package main

MAX_V      :: 128
MAX_E      :: 1536
MAX_COLORS :: 128

Edge :: struct {
	u:     u16,
	v:     u16,
	color: u16,
	cost:  i32,
}

Matroid_Instance :: struct {
	num_v:      u32,
	num_e:      u32,
	num_colors: u32,
	edges:      [MAX_E]Edge,
	color_cap:  [MAX_COLORS]u16,
}

Intersect_Result :: struct {
	card:           u32,
	greedy_card:    u32,
	aug_rounds:     u32,
	max_aug_len:    u32,
	total_cost:     i64,
	dual_r1:        u32,
	dual_r2:        u32,
	in_I:           [MAX_E]bool,
	reachable_R:    [MAX_E]bool,
	verified:       bool,
}

fnv1a64_init :: proc "contextless" () -> u64 {
	return 14695981039346656037
}

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := v
	acc := h
	for i := 0; i < 8; i += 1 {
		acc ~= x & 0xFF
		acc *= 1099511628211
		x >>= 8
	}
	return acc
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}
