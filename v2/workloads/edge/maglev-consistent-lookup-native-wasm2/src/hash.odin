package main

// SipHash-2-4 (64-bit) and FNV-1a / Murmur-style 64-bit hash helpers for Maglev offset/skip generation.

sip_rotl :: #force_inline proc "contextless" (x: u64, b: u64) -> u64 {
	return (x << b) | (x >> (64 - b))
}

sip_round :: #force_inline proc "contextless" (v0, v1, v2, v3: ^u64) {
	v0^ += v1^
	v1^ = sip_rotl(v1^, 13)
	v1^ ~= v0^
	v0^ = sip_rotl(v0^, 32)
	v2^ += v3^
	v3^ = sip_rotl(v3^, 16)
	v3^ ~= v2^
	v0^ += v3^
	v3^ = sip_rotl(v3^, 21)
	v3^ ~= v0^
	v2^ += v1^
	v1^ = sip_rotl(v1^, 17)
	v1^ ~= v2^
	v2^ = sip_rotl(v2^, 32)
}

siphash24 :: proc "contextless" (key0: u64, key1: u64, data: []u8) -> u64 {
	v0 := u64(0x736f6d6570736575) ~ key0
	v1 := u64(0x646f72616e646f6d) ~ key1
	v2 := u64(0x6c7967656e657261) ~ key0
	v3 := u64(0x7465646279746573) ~ key1

	n := len(data)
	blocks := n / 8
	i := 0
	for i < blocks {
		off := i * 8
		m := u64(data[off]) |
		     (u64(data[off + 1]) << 8) |
		     (u64(data[off + 2]) << 16) |
		     (u64(data[off + 3]) << 24) |
		     (u64(data[off + 4]) << 32) |
		     (u64(data[off + 5]) << 40) |
		     (u64(data[off + 6]) << 48) |
		     (u64(data[off + 7]) << 56)
		v3 ~= m
		sip_round(&v0, &v1, &v2, &v3)
		sip_round(&v0, &v1, &v2, &v3)
		v0 ~= m
		i += 1
	}

	b := u64(n & 0xff) << 56
	rem := n & 7
	tail := blocks * 8
	if rem >= 7 { b |= u64(data[tail + 6]) << 48 }
	if rem >= 6 { b |= u64(data[tail + 5]) << 40 }
	if rem >= 5 { b |= u64(data[tail + 4]) << 32 }
	if rem >= 4 { b |= u64(data[tail + 3]) << 24 }
	if rem >= 3 { b |= u64(data[tail + 2]) << 16 }
	if rem >= 2 { b |= u64(data[tail + 1]) << 8 }
	if rem >= 1 { b |= u64(data[tail]) }

	v3 ~= b
	sip_round(&v0, &v1, &v2, &v3)
	sip_round(&v0, &v1, &v2, &v3)
	v0 ~= b
	v2 ~= 0xff
	sip_round(&v0, &v1, &v2, &v3)
	sip_round(&v0, &v1, &v2, &v3)
	sip_round(&v0, &v1, &v2, &v3)
	sip_round(&v0, &v1, &v2, &v3)
	return v0 ~ v1 ~ v2 ~ v3
}

fnv1a64_bytes :: proc "contextless" (data: []u8, seed: u64 = 14695981039346656037) -> u64 {
	h := seed
	for b in data {
		h ~= u64(b)
		h *= 1099511628211
	}
	return h
}

fnv1a64_u64 :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

splitmix64 :: #force_inline proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}
