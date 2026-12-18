package main

fnv1a64_mix :: proc "contextless" (h: u64, data: []u8) -> u64 {
	acc := h
	for b in data {
		acc ~= u64(b)
		acc *= 0x100000001b3
	}
	return acc
}

eq_bytes :: proc "contextless" (a, b: []u8) -> bool {
	if len(a) != len(b) do return false
	for i in 0..<len(a) {
		if a[i] != b[i] do return false
	}
	return true
}

verify_rfc_vectors :: proc "contextless" () -> bool {
	abc := [3]u8{'a', 'b', 'c'}
	out: [64]u8

	// RFC 7693 Appendix A: BLAKE2b-512("abc")
	exp_abc := [64]u8{
		0xba, 0x80, 0xa5, 0x3f, 0x98, 0x1c, 0x4d, 0x0d,
		0x6a, 0x27, 0x97, 0xb6, 0x9f, 0x12, 0xf6, 0xe9,
		0x4c, 0x21, 0x2f, 0x14, 0x68, 0x5a, 0xc4, 0xb7,
		0x4b, 0x12, 0xbb, 0x6f, 0xdb, 0xff, 0xa2, 0xd1,
		0x7d, 0x87, 0xc5, 0x39, 0x2a, 0xab, 0x79, 0x2d,
		0xc2, 0x52, 0xd5, 0xde, 0x45, 0x33, 0xcc, 0x95,
		0x18, 0xd3, 0x8a, 0xa8, 0xdb, 0xf1, 0x92, 0x5a,
		0xb9, 0x23, 0x86, 0xed, 0xd4, 0x00, 0x99, 0x23,
	}
	st: Blake2b_State
	blake2b_init(&st, 64, nil, nil, nil)
	blake2b_update(&st, abc[:])
	blake2b_final(&st, out[:])
	if !eq_bytes(out[:], exp_abc[:]) do return false

	// Keyed BLAKE2b-512("abc", key = 0x00..0x3f)
	key: [64]u8
	for i in 0..<64 {
		key[i] = u8(i)
	}
	exp_keyed := [64]u8{
		0x06, 0xbb, 0xc3, 0xde, 0xdf, 0x13, 0xa3, 0x11,
		0x39, 0x49, 0x86, 0x55, 0x25, 0x1b, 0x75, 0x88,
		0xcc, 0xd3, 0xbb, 0x5a, 0xaa, 0x07, 0x1b, 0x2d,
		0x44, 0xd8, 0xe0, 0xa0, 0x40, 0x95, 0x57, 0x9e,
		0xd5, 0x90, 0xfb, 0xfd, 0xcf, 0x94, 0x1f, 0x43,
		0x70, 0xce, 0x5c, 0xe6, 0x23, 0x62, 0x4e, 0x7a,
		0x76, 0xd3, 0x3e, 0x7a, 0x81, 0x09, 0xdc, 0xda,
		0x9b, 0x57, 0xd7, 0x2f, 0x8f, 0x8e, 0xfa, 0x51,
	}
	blake2b_init(&st, 64, key[:], nil, nil)
	blake2b_update(&st, abc[:1])
	blake2b_update(&st, abc[1:])
	blake2b_final(&st, out[:])
	if !eq_bytes(out[:], exp_keyed[:]) do return false

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_rfc_vectors() do return 0

	checksum: u64 = 0xcbf29ce484222325
	msg: [768]u8
	key: [64]u8
	salt: [16]u8
	personal: [16]u8
	digest: [64]u8

	outlens := [5]u8{16, 20, 32, 48, 64}
	keylens := [4]int{0, 16, 32, 64}

	for round in 0..<128 {
		msg_len := (round * 53 + 17) % 768
		for i in 0..<msg_len {
			msg[i] = u8((i * 89 + round * 43 + 11) & 0xff)
		}
		klen := keylens[round & 3]
		for i in 0..<klen {
			key[i] = u8((round * 23 + i * 13 + 7) & 0xff)
		}
		for i in 0..<16 {
			salt[i] = u8((round * 5 + i * 19) & 0xff)
			personal[i] = u8((round * 7 + i * 31) & 0xff)
		}

		olen := outlens[round % 5]
		st: Blake2b_State
		blake2b_init(
			&st,
			olen,
			key[:klen],
			(round & 2) != 0 ? salt[:] : nil,
			(round & 4) != 0 ? personal[:] : nil,
		)

		off := 0
		step := 13 + (round % 97)
		for off < msg_len {
			take := min(msg_len - off, step)
			blake2b_update(&st, msg[off : off+take])
			off += take
			step = (step * 5 + 11) % 113 + 1
		}
		blake2b_final(&st, digest[:olen])
		checksum = fnv1a64_mix(checksum, digest[:olen])
	}

	return checksum
}
