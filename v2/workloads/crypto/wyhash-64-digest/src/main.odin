package main

import "base:intrinsics"

BUF_SIZE :: 16384
g_buf:   [BUF_SIZE + 32]u8
g_stage: [1024 + 32]u8

fnv1a64_u64 :: proc "contextless" (h_in, v: u64) -> u64 {
	h := h_in
	for s := u32(0); s < 64; s += 8 {
		h ~= (v >> s) & 0xff
		h *= 1099511628211
	}
	return h
}

verify_wyhash_properties :: proc "contextless" () -> bool {
	// Verify length edge cases (0..128) across misaligned buffer offsets 0..15
	msg: [128]u8
	for i := 0; i < 128; i += 1 {
		msg[i] = u8((i * 73 + 19) & 0xff)
	}

	test_lens := [?]int{0, 1, 2, 3, 4, 7, 8, 9, 15, 16, 17, 31, 32, 47, 48, 49, 64, 96, 128}
	for li := 0; li < len(test_lens); li += 1 {
		n := test_lens[li]
		ref_h, _ := wyhash_v4(msg[:n], 0x123456789abcdef0, WYP_DEFAULT)
		for off := 1; off <= 15; off += 1 {
			if n > 0 {
				intrinsics.mem_copy(&g_stage[off], &msg[0], n)
			}
			mis_h, _ := wyhash_v4(g_stage[off:off + n], 0x123456789abcdef0, WYP_DEFAULT)
			if mis_h != ref_h {
				return false
			}
		}
	}

	// Verify strict avalanche criterion: flipping each bit of a 64B input flips >= 12 bits (average ~32)
	base_h, _ := wyhash_v4(msg[:64], 0, WYP_DEFAULT)
	total_flips := u64(0)
	for bit := 0; bit < 64 * 8; bit += 1 {
		msg[bit >> 3] ~= u8(1 << u32(bit & 7))
		fh, _ := wyhash_v4(msg[:64], 0, WYP_DEFAULT)
		msg[bit >> 3] ~= u8(1 << u32(bit & 7))
		flips := intrinsics.count_ones(base_h ~ fh)
		if flips < 12 {
			return false
		}
		total_flips += flips
	}
	// Mean Hamming distance across 512 bit flips should be close to 32 (within [28, 36])
	avg_flips := total_flips / 512
	if avg_flips < 28 || avg_flips > 36 {
		return false
	}

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	h := u64(14695981039346656037)
	if !verify_wyhash_properties() {
		return 0xDEAD0001
	}

	// Populate deterministic bulk buffer via wyrand PRNG
	prng := u64(0x7779686173687634)
	for i := 0; i < BUF_SIZE; i += 8 {
		v := wyrand(&prng)
		for b := 0; b < 8; b += 1 {
			g_buf[i + b] = u8(v >> u32(b * 8))
		}
	}

	// Derive custom secret via wyhash_make_secret
	custom_secret := wyhash_make_secret(0x9e3779b97f4a7c15)
	for i := 0; i < 4; i += 1 {
		h = fnv1a64_u64(h, custom_secret[i])
	}

	// Hash short keys (1..64 bytes) and bulk slices across misaligned offsets
	seed := u64(0xfeedfacecafebeef)
	for round := 0; round < 64; round += 1 {
		off := round & 15
		short_len := (round * 7) % 65
		sh, next_seed := wyhash_v4(g_buf[off:off + short_len], seed, WYP_DEFAULT)
		h = fnv1a64_u64(h, sh)

		bulk_len := BUF_SIZE - (round * 197)
		bh, _ := wyhash_v4(g_buf[off:off + bulk_len], next_seed, custom_secret)
		h = fnv1a64_u64(h, bh)
		seed = bh ~ wyrand(&prng)
	}

	return h
}
