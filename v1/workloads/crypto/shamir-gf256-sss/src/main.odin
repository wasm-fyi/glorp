package main

gf_tables: GF256_Tables
all_shares: [MAX_SHARES]Share
subset_shares: [MAX_THRESHOLD]Share
secret_buf: [MAX_SECRET_LEN]u8
recovered_buf: [MAX_SECRET_LEN]u8

mix64 :: #force_inline proc "contextless" (h_in, x: u64) -> u64 {
	h := h_in ~ x
	h *= 0x100000001b3
	h ~= h >> 33
	h *= 0xff51afd7ed558ccd
	h ~= h >> 33
	return h
}

fold_bytes :: proc "contextless" (h_in: u64, data: []u8) -> u64 {
	h := h_in
	i := 0
	for i + 8 <= len(data) {
		w :=
			u64(data[i + 0]) |
			(u64(data[i + 1]) << 8) |
			(u64(data[i + 2]) << 16) |
			(u64(data[i + 3]) << 24) |
			(u64(data[i + 4]) << 32) |
			(u64(data[i + 5]) << 40) |
			(u64(data[i + 6]) << 48) |
			(u64(data[i + 7]) << 56)
		h = mix64(h, w)
		i += 8
	}
	for i < len(data) {
		h = mix64(h, u64(data[i]))
		i += 1
	}
	return h
}

bytes_eq :: proc "contextless" (a, b: []u8) -> bool {
	if len(a) != len(b) {
		return false
	}
	diff: u8 = 0
	for i in 0 ..< len(a) {
		diff |= a[i] ~ b[i]
	}
	return diff == 0
}

// Known-answer check for (k=3, n=5) polynomial over GF(2^8) with explicit coefficients.
verify_shamir_kat :: proc "contextless" (tbl: ^GF256_Tables) -> bool {
	// f(x) = 0x53 + 0xa7*x + 0x2d*x^2 over GF(2^8) mod 0x11B
	// Evaluate at x = 1, 2, 3, 4, 5 and recover from {2, 4, 5}.
	coeffs := [3]u8{0x53, 0xa7, 0x2d}
	test_shares: [3]Share
	xs := [3]u8{2, 4, 5}
	for i in 0 ..< 3 {
		test_shares[i].x = xs[i]
		test_shares[i].y[0] = eval_poly_horner(tbl, coeffs[:], 3, xs[i])
	}
	out: [1]u8
	if !shamir_recover(tbl, test_shares[:], 3, 1, out[:]) {
		return false
	}
	return out[0] == 0x53
}

@(export)
benchmark :: proc "c" () -> u64 {
	gf256_init(&gf_tables)
	if !gf256_verify_tables(&gf_tables) {
		return 0xdead000100000001
	}
	if !verify_shamir_kat(&gf_tables) {
		return 0xdead000200000002
	}

	digest: u64 = 0xcbf29ce484222325

	Config :: struct {
		k:          int,
		n:          int,
		secret_len: int,
	}
	configs := [5]Config{
		{2, 4, 32},
		{3, 5, 64},
		{5, 9, 128},
		{8, 15, 192},
		{12, 24, 256},
	}

	for cfg_idx in 0 ..< len(configs) {
		cfg := configs[cfg_idx]
		rng := 0x243f6a8885a308d3 ~ (u64(cfg_idx) * 0x9e3779b97f4a7c15)
		for b in 0 ..< cfg.secret_len {
			secret_buf[b] = u8(splitmix64(&rng) >> 24)
		}

		split_seed := 0x13198a2e03707344 ~ (u64(cfg_idx) * 0xbf58476d1ce4e5b9)
		if !shamir_split(&gf_tables, secret_buf[:cfg.secret_len], cfg.k, cfg.n, split_seed, all_shares[:]) {
			return 0xdead000300000000 | u64(cfg_idx)
		}

		// Fold generated shares into digest
		for s in 0 ..< cfg.n {
			digest = mix64(digest, u64(all_shares[s].x))
			digest = fold_bytes(digest, all_shares[s].y[:cfg.secret_len])
		}

		// Recover using 4 distinct k-subsets (strided rotations over [0..n-1])
		for trial in 0 ..< 4 {
			stride := 1 + trial
			for i in 0 ..< cfg.k {
				idx := (trial * 2 + i * stride) % cfg.n
				// Ensure unique index if gcd(stride, n) != 1 by stepping linearly
				for dup := 0; dup < i; dup += 1 {
					if all_shares[idx].x == subset_shares[dup].x {
						idx = (idx + 1) % cfg.n
						dup = -1
					}
				}
				subset_shares[i] = all_shares[idx]
			}

			if !shamir_recover(&gf_tables, subset_shares[:cfg.k], cfg.k, cfg.secret_len, recovered_buf[:]) {
				return 0xdead000400000000 | u64(cfg_idx)
			}
			if !bytes_eq(secret_buf[:cfg.secret_len], recovered_buf[:cfg.secret_len]) {
				return 0xdead000500000000 | u64(cfg_idx)
			}
			digest = fold_bytes(digest, recovered_buf[:cfg.secret_len])
		}

		// Proactive share refresh + re-verification from rotated k-subset
		refresh_seed := 0xa4093822299f31d0 ~ u64(cfg_idx)
		shamir_refresh(&gf_tables, all_shares[:], cfg.k, cfg.n, cfg.secret_len, refresh_seed)
		for i in 0 ..< cfg.k {
			subset_shares[i] = all_shares[cfg.n - 1 - i]
		}
		if !shamir_recover(&gf_tables, subset_shares[:cfg.k], cfg.k, cfg.secret_len, recovered_buf[:]) {
			return 0xdead000600000000 | u64(cfg_idx)
		}
		if !bytes_eq(secret_buf[:cfg.secret_len], recovered_buf[:cfg.secret_len]) {
			return 0xdead000700000000 | u64(cfg_idx)
		}
		digest = fold_bytes(digest, all_shares[0].y[:cfg.secret_len])
	}

	return digest
}
