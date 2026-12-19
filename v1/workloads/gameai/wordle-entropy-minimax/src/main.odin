package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 0x100000001b3
	}
	return acc
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_wordlist() {
		return 0xDEAD0001
	}
	if !verify_feedback_rules() {
		return 0xDEAD0002
	}

	build_pattern_matrix()

	checksum: u64 = 14695981039346656037

	// 1. Evaluate all candidate opening guesses across full dictionary
	all_cands: [NUM_WORDS]u16
	all_mask: [NUM_WORDS]bool
	for i := 0; i < NUM_WORDS; i += 1 {
		all_cands[i] = u16(i)
		all_mask[i] = true
	}

	opener := choose_best_guess(all_cands[:], &all_mask)
	if opener.entropy < 3.0 {
		return 0xDEAD0003
	}

	checksum = fnv1a64_u64(checksum, u64(opener.word_idx))
	checksum = fnv1a64_u64(checksum, u64(i64(opener.entropy * 65536.0)))
	checksum = fnv1a64_u64(checksum, u64(opener.max_bucket))
	checksum = fnv1a64_u64(checksum, u64(i64(opener.expected_bucket * 256.0)))

	// Mix top-16 opener entropies into checksum
	for i := 0; i < 16; i += 1 {
		ent, mb, eb := eval_guess_partition(u16(i), all_cands[:])
		checksum = fnv1a64_u64(checksum, u64(i64(ent * 65536.0)))
		checksum = fnv1a64_u64(checksum, u64(mb))
		checksum = fnv1a64_u64(checksum, u64(i64(eb * 256.0)))
	}

	// 2. Solve 32 diverse secrets end-to-end using optimal Shannon-entropy + minimax solver
	total_turns: u32 = 0
	max_turns: u8 = 0
	trail: [8]u16

	for k := 0; k < 32; k += 1 {
		secret := u16((k*7 + 13) % NUM_WORDS)
		turns := solve_wordle_game(secret, opener.word_idx, &trail)
		if turns == 255 || turns > 6 {
			return 0xDEAD0004
		}
		total_turns += u32(turns)
		if turns > max_turns {
			max_turns = turns
		}
		checksum = fnv1a64_u64(checksum, u64(turns))
		for t: u8 = 0; t < turns; t += 1 {
			checksum = fnv1a64_u64(checksum, u64(trail[t]))
		}
	}

	checksum = fnv1a64_u64(checksum, u64(total_turns))
	checksum = fnv1a64_u64(checksum, u64(max_turns))
	return checksum
}
