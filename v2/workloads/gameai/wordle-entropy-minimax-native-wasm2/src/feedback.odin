package main

NUM_PATTERNS :: 243

g_patterns: [NUM_WORDS][NUM_WORDS]u8

// Encodes 5-letter Wordle feedback in base-3: p[0] + 3*p[1] + 9*p[2] + 27*p[3] + 81*p[4]
// where 0 = gray, 1 = yellow, 2 = green.
compute_feedback :: proc "contextless" (guess, secret: [5]u8) -> u8 {
	var_trits: [5]u8
	counts: [26]u8

	for i := 0; i < 5; i += 1 {
		if guess[i] == secret[i] {
			var_trits[i] = 2
		} else {
			counts[secret[i] - 'a'] += 1
		}
	}

	for i := 0; i < 5; i += 1 {
		if var_trits[i] == 0 {
			ch := guess[i] - 'a'
			if counts[ch] > 0 {
				var_trits[i] = 1
				counts[ch] -= 1
			}
		}
	}

	code := u8(var_trits[0] + 3*var_trits[1] + 9*var_trits[2] + 27*var_trits[3] + 81*var_trits[4])
	return code
}

build_pattern_matrix :: proc "contextless" () {
	for g := 0; g < NUM_WORDS; g += 1 {
		gw := WORDS[g]
		for s := 0; s < NUM_WORDS; s += 1 {
			g_patterns[g][s] = compute_feedback(gw, WORDS[s])
		}
	}
}

encode_trits :: proc "contextless" (t0, t1, t2, t3, t4: u8) -> u8 {
	return t0 + 3*t1 + 9*t2 + 27*t3 + 81*t4
}

verify_feedback_rules :: proc "contextless" () -> bool {
	// SPEED vs EERIE -> S(0), P(0), E(1), E(1), D(0)
	c1 := compute_feedback({'s','p','e','e','d'}, {'e','e','r','i','e'})
	if c1 != encode_trits(0, 0, 1, 1, 0) {
		return false
	}
	// ABBEY vs BABES -> A(1), B(1), B(2), E(2), Y(0)
	c2 := compute_feedback({'a','b','b','e','y'}, {'b','a','b','e','s'})
	if c2 != encode_trits(1, 1, 2, 2, 0) {
		return false
	}
	// ROBOT vs FLOOR -> R(1), O(1), B(0), O(2), T(0)
	c3 := compute_feedback({'r','o','b','o','t'}, {'f','l','o','o','r'})
	if c3 != encode_trits(1, 1, 0, 2, 0) {
		return false
	}
	// Exact match -> 242
	c4 := compute_feedback({'c','r','a','n','e'}, {'c','r','a','n','e'})
	if c4 != 242 {
		return false
	}
	return true
}
