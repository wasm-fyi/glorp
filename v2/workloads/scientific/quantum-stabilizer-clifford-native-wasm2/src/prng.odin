package main

Rng :: struct {
	s: [4]u64,
}

splitmix64 :: proc "contextless" (x: ^u64) -> u64 {
	x^ += 0x9e3779b97f4a7c15
	z := x^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

rotl64 :: proc "contextless" (x: u64, k: uint) -> u64 {
	return (x << k) | (x >> (64 - k))
}

rng_seed :: proc "contextless" (r: ^Rng, seed: u64) {
	x := seed
	r.s[0] = splitmix64(&x)
	r.s[1] = splitmix64(&x)
	r.s[2] = splitmix64(&x)
	r.s[3] = splitmix64(&x)
}

rng_next_u64 :: proc "contextless" (r: ^Rng) -> u64 {
	res := rotl64(r.s[1] * 5, 7) * 9
	t := r.s[1] << 17
	r.s[2] ~= r.s[0]
	r.s[3] ~= r.s[1]
	r.s[1] ~= r.s[2]
	r.s[0] ~= r.s[3]
	r.s[2] ~= t
	r.s[3] = rotl64(r.s[3], 45)
	return res
}

rng_next_bit :: proc "contextless" (r: ^Rng) -> u8 {
	return u8(rng_next_u64(r) & 1)
}

rng_next_u32 :: proc "contextless" (r: ^Rng, bound: u32) -> u32 {
	if bound <= 1 do return 0
	return u32(((rng_next_u64(r) >> 32) * u64(bound)) >> 32)
}

fnv1a_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	val := v
	for i := 0; i < 8; i += 1 {
		acc ~= (val & 0xFF)
		acc *= 1099511628211
		val >>= 8
	}
	return acc
}
