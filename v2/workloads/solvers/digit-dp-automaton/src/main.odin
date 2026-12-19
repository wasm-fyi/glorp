package main

import "core:simd"

g_ac: AhoCorasick
g_ws: DpWorkspace

fnv1a64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h
	w := v
	for i := 0; i < 8; i += 1 {
		x ~= (w & 0xFF)
		x *= 1099511628211
		w >>= 8
	}
	return x
}

// Brute-force oracle on small integer ranges [lo, hi] for exact cross-verification.
naive_count_decimal :: proc "contextless" (ac: ^AhoCorasick, lo: u32, hi: u32) -> u64 {
	cnt: u64 = 0
	buf: [16]u8
	for x := lo; x <= hi; x += 1 {
		if x == 0 {
			buf[0] = 0
			if !ac_matches_forbidden(ac, buf[:1]) {
				cnt += 1
			}
			continue
		}
		tmp := x
		n := 0
		rev: [16]u8
		for tmp > 0 {
			rev[n] = u8(tmp % 10)
			tmp /= 10
			n += 1
		}
		for i := 0; i < n; i += 1 {
			buf[i] = rev[n - 1 - i]
		}
		if !ac_matches_forbidden(ac, buf[:n]) {
			cnt += 1
		}
	}
	return cnt
}

u32_to_digits :: proc "contextless" (val: u32, out: []u8) {
	tmp := val
	for i := len(out) - 1; i >= 0; i -= 1 {
		out[i] = u8(tmp % 10)
		tmp /= 10
	}
}

synth_big_number :: proc "contextless" (seed_in: u64, length: int, base: u8, out: []u8) {
	s := seed_in
	for i := 0; i < length; i += 1 {
		s = s * 6364136223846793005 + 1442695040888963407
		d := u8((s >> 32) % u64(base))
		if i == 0 && d == 0 {
			d = 1
		}
		out[i] = d
	}
}

// SIMD128 automaton transition table fingerprint
hash_automaton_simd :: proc "contextless" (ac: ^AhoCorasick, h: u64) -> u64 {
	acc := U32x4{0, 0, 0, 0}
	for s := 0; s < ac.num_states; s += 1 {
		for c := 0; c + 4 <= ac.alphabet; c += 4 {
			v := U32x4{
				u32(ac.next[s][c + 0]),
				u32(ac.next[s][c + 1]),
				u32(ac.next[s][c + 2]),
				u32(ac.next[s][c + 3]),
			}
			acc = acc * U32x4{16777619, 16777619, 16777619, 16777619} ~ v
		}
	}
	arr := simd.to_array(acc)
	res := h
	for i := 0; i < 4; i += 1 {
		res = fnv1a64(res, u64(arr[i]))
	}
	return res
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 14695981039346656037

	// 1. Small exact cross-validation against brute force
	{
		ac_init(&g_ac, 10)
		p1 := [?]u8{1, 3}
		p2 := [?]u8{4, 2, 0}
		p3 := [?]u8{6, 6, 6}
		p4 := [?]u8{0, 0, 7}
		p5 := [?]u8{9, 9}
		ac_insert_pattern(&g_ac, p1[:], true, 0)
		ac_insert_pattern(&g_ac, p2[:], true, 0)
		ac_insert_pattern(&g_ac, p3[:], true, 0)
		ac_insert_pattern(&g_ac, p4[:], true, 0)
		ac_insert_pattern(&g_ac, p5[:], true, 0)
		ac_build(&g_ac)
		checksum = hash_automaton_simd(&g_ac, checksum)

		l_buf: [6]u8
		r_buf: [6]u8
		u32_to_digits(137, l_buf[:])
		u32_to_digits(24999, r_buf[:])
		c1, c2 := count_range_avoiding(&g_ws, &g_ac, l_buf[:], r_buf[:])
		oracle := naive_count_decimal(&g_ac, 137, 24999)
		if c1 != oracle || c2 != oracle {
			return 0xDEAD0001
		}
		checksum = fnv1a64(checksum, c1)
	}

	// 2. Huge 48-digit decimal [L, R] ranges avoiding overlapping forbidden substrings
	{
		ac_init(&g_ac, 10)
		pats := [?][6]u8{
			{1, 3, 0, 0, 0, 0},
			{3, 1, 3, 0, 0, 0},
			{6, 6, 6, 0, 0, 0},
			{4, 2, 0, 0, 0, 0},
			{0, 0, 7, 0, 0, 0},
			{9, 8, 7, 6, 0, 0},
			{1, 2, 3, 4, 5, 0},
			{5, 4, 3, 2, 1, 0},
			{8, 8, 8, 8, 0, 0},
			{7, 7, 7, 0, 0, 0},
		}
		lens := [?]int{2, 3, 3, 3, 3, 4, 5, 5, 4, 3}
		for i := 0; i < len(pats); i += 1 {
			ac_insert_pattern(&g_ac, pats[i][:lens[i]], true, 0)
		}
		ac_build(&g_ac)
		checksum = hash_automaton_simd(&g_ac, checksum)

		l_big: [64]u8
		r_big: [64]u8
		for trial := 0; trial < 4; trial += 1 {
			n_len := 24 + trial * 12 // 24, 36, 48, 60 digits
			synth_big_number(u64(0x1111_2222) + u64(trial * 97), n_len, 10, l_big[:n_len])
			synth_big_number(u64(0x9999_8888) + u64(trial * 131), n_len, 10, r_big[:n_len])
			// Ensure L < R by setting leading digit of L=1, R=8
			l_big[0] = 1
			r_big[0] = 8
			c1, c2 := count_range_avoiding(&g_ws, &g_ac, l_big[:n_len], r_big[:n_len])
			checksum = fnv1a64(checksum, c1)
			checksum = fnv1a64(checksum, c2)
		}
	}

	// 3. Constrained digit DP: avoid forbidden patterns + require two substrings + digit sum mod 7
	{
		ac_init(&g_ac, 10)
		f1 := [?]u8{1, 3}
		f2 := [?]u8{6, 6}
		f3 := [?]u8{0, 0, 0}
		f4 := [?]u8{4, 4, 4}
		r1 := [?]u8{7, 3}
		r2 := [?]u8{2, 9}
		ac_insert_pattern(&g_ac, f1[:], true, 0)
		ac_insert_pattern(&g_ac, f2[:], true, 0)
		ac_insert_pattern(&g_ac, f3[:], true, 0)
		ac_insert_pattern(&g_ac, f4[:], true, 0)
		ac_insert_pattern(&g_ac, r1[:], false, 1)
		ac_insert_pattern(&g_ac, r2[:], false, 2)
		ac_build(&g_ac)
		checksum = hash_automaton_simd(&g_ac, checksum)

		l_big: [32]u8
		r_big: [32]u8
		synth_big_number(0xABCDEF012345, 32, 10, l_big[:])
		synth_big_number(0xFEDCBA987654, 32, 10, r_big[:])
		l_big[0] = 2
		r_big[0] = 9
		for rem := 0; rem < 7; rem += 1 {
			c1, c2 := count_range_constrained(&g_ws, &g_ac, l_big[:], r_big[:], 7, rem, 3)
			checksum = fnv1a64(checksum, c1)
			checksum = fnv1a64(checksum, c2)
		}
	}

	// 4. Base-16 hex ID space avoiding sentinel hex substrings
	{
		ac_init(&g_ac, 16)
		hx1 := [?]u8{0xD, 0xE, 0xA, 0xD}
		hx2 := [?]u8{0xB, 0xE, 0xE, 0xF}
		hx3 := [?]u8{0xC, 0xA, 0xF, 0xE}
		hx4 := [?]u8{0x0, 0x0, 0x0, 0x0}
		hx5 := [?]u8{0xF, 0xF, 0xF}
		ac_insert_pattern(&g_ac, hx1[:], true, 0)
		ac_insert_pattern(&g_ac, hx2[:], true, 0)
		ac_insert_pattern(&g_ac, hx3[:], true, 0)
		ac_insert_pattern(&g_ac, hx4[:], true, 0)
		ac_insert_pattern(&g_ac, hx5[:], true, 0)
		ac_build(&g_ac)
		checksum = hash_automaton_simd(&g_ac, checksum)

		l_hex: [32]u8
		r_hex: [32]u8
		synth_big_number(0x424242, 32, 16, l_hex[:])
		synth_big_number(0x999999, 32, 16, r_hex[:])
		l_hex[0] = 1
		r_hex[0] = 14
		c1, c2 := count_range_avoiding(&g_ws, &g_ac, l_hex[:], r_hex[:])
		checksum = fnv1a64(checksum, c1)
		checksum = fnv1a64(checksum, c2)
	}

	return checksum
}
