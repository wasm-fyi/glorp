package main

// Pure contextless log2(x) for x > 0 using IEEE-754 exponent extraction and arctanh-series ln(m).
log2_f64 :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 {
		return 0.0
	}
	bits := transmute(u64)x
	exp_raw := i32((bits >> 52) & 0x7FF) - 1023
	mant_bits := (bits & 0x000F_FFFF_FFFF_FFFF) | 0x3FF0_0000_0000_0000
	m := transmute(f64)mant_bits
	exp_f := f64(exp_raw)

	// Reduce m into [sqrt(0.5), sqrt(2)] for rapid series convergence
	if m > 1.4142135623730951 {
		m *= 0.5
		exp_f += 1.0
	}

	u := (m - 1.0) / (m + 1.0)
	u2 := u * u
	// 2 * (u + u^3/3 + u^5/5 + u^7/7 + u^9/9 + u^11/11 + u^13/13)
	poly := 1.0 + u2*(1.0/3.0 + u2*(1.0/5.0 + u2*(1.0/7.0 + u2*(1.0/9.0 + u2*(1.0/11.0 + u2*(1.0/13.0))))))
	ln_m := 2.0 * u * poly
	INV_LN2 :: 1.4426950408889634
	return exp_f + ln_m * INV_LN2
}

GuessChoice :: struct {
	word_idx:        u16,
	entropy:         f64,
	max_bucket:      u16,
	expected_bucket: f64,
}

eval_guess_partition :: proc "contextless" (guess_idx: u16, candidates: []u16) -> (entropy: f64, max_bucket: u16, expected_bucket: f64) {
	buckets: [NUM_PATTERNS]u16
	row := &g_patterns[guess_idx]
	n := len(candidates)

	for i := 0; i < n; i += 1 {
		p := row[candidates[i]]
		buckets[p] += 1
	}

	inv_n := 1.0 / f64(n)
	log2_n := log2_f64(f64(n))

	sum_c_log_c := 0.0
	sum_c2 := 0.0
	max_b: u16 = 0

	for p := 0; p < NUM_PATTERNS; p += 1 {
		c := buckets[p]
		if c > 0 {
			if c > max_b {
				max_b = c
			}
			fc := f64(c)
			sum_c_log_c += fc * log2_f64(fc)
			sum_c2 += fc * fc
		}
	}

	// H = log2(N) - (1/N) * sum(c * log2(c))
	entropy = log2_n - sum_c_log_c * inv_n
	max_bucket = max_b
	expected_bucket = sum_c2 * inv_n
	return
}

choose_best_guess :: proc "contextless" (candidates: []u16, is_cand_mask: ^[NUM_WORDS]bool) -> GuessChoice {
	n := len(candidates)
	if n == 1 {
		return GuessChoice{word_idx = candidates[0], entropy = 0.0, max_bucket = 1, expected_bucket = 1.0}
	}
	if n == 2 {
		return GuessChoice{word_idx = candidates[0], entropy = 1.0, max_bucket = 1, expected_bucket = 1.0}
	}

	best := GuessChoice{
		word_idx        = candidates[0],
		entropy         = -1.0,
		max_bucket      = 0xFFFF,
		expected_bucket = 1.0e18,
	}
	best_score: f64 = -1.0e18

	for g := 0; g < NUM_WORDS; g += 1 {
		ent, mb, exp_b := eval_guess_partition(u16(g), candidates)
		// Slightly prefer guessing an active candidate (probabilistic 1/N win bonus)
		win_bonus := 0.0
		if is_cand_mask[g] {
			win_bonus = 1.0 / f64(n)
		}
		// Combined information-gain + minimax tie-breaker score
		score := ent + 0.05*win_bonus - 1.0e-4*f64(mb) - 1.0e-5*exp_b
		if score > best_score + 1.0e-12 {
			best_score = score
			best = GuessChoice{
				word_idx        = u16(g),
				entropy         = ent,
				max_bucket      = mb,
				expected_bucket = exp_b,
			}
		}
	}
	return best
}

solve_wordle_game :: proc "contextless" (secret_idx: u16, opener_idx: u16, trail: ^[8]u16) -> u8 {
	cands: [NUM_WORDS]u16
	next_cands: [NUM_WORDS]u16
	cand_mask: [NUM_WORDS]bool

	for i := 0; i < NUM_WORDS; i += 1 {
		cands[i] = u16(i)
		cand_mask[i] = true
	}
	cand_len := NUM_WORDS

	var_turns: u8 = 0
	guess_idx := opener_idx

	for var_turns < 8 {
		trail[var_turns] = guess_idx
		var_turns += 1

		pat := g_patterns[guess_idx][secret_idx]
		if pat == 242 {
			return var_turns
		}

		// Filter remaining candidates consistent with observed feedback
		new_len := 0
		for i := 0; i < cand_len; i += 1 {
			c := cands[i]
			if g_patterns[guess_idx][c] == pat {
				next_cands[new_len] = c
				new_len += 1
			} else {
				cand_mask[c] = false
			}
		}
		for i := 0; i < new_len; i += 1 {
			cands[i] = next_cands[i]
		}
		cand_len = new_len
		if cand_len == 0 {
			return 255
		}

		choice := choose_best_guess(cands[:cand_len], &cand_mask)
		guess_idx = choice.word_idx
	}
	return 255
}
