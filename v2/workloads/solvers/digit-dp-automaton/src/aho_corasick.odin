package main

MAX_AC_STATES :: 192
MAX_ALPHABET :: 16

AhoCorasick :: struct {
	num_states:   int,
	alphabet:     int,
	next:         [MAX_AC_STATES][MAX_ALPHABET]u16,
	fail:         [MAX_AC_STATES]u16,
	forbidden:    [MAX_AC_STATES]bool,
	required_msk: [MAX_AC_STATES]u32,
	bfs_queue:    [MAX_AC_STATES]u16,
}

ac_init :: proc "contextless" (ac: ^AhoCorasick, alphabet: int) {
	ac.num_states = 1
	ac.alphabet = alphabet
	for s := 0; s < MAX_AC_STATES; s += 1 {
		for c := 0; c < MAX_ALPHABET; c += 1 {
			ac.next[s][c] = 0
		}
		ac.fail[s] = 0
		ac.forbidden[s] = false
		ac.required_msk[s] = 0
	}
}

ac_insert_pattern :: proc "contextless" (
	ac: ^AhoCorasick,
	digits: []u8,
	is_forbidden: bool,
	req_bit: u32,
) -> bool {
	state := 0
	for i := 0; i < len(digits); i += 1 {
		d := int(digits[i])
		if d < 0 || d >= ac.alphabet {
			return false
		}
		nxt := int(ac.next[state][d])
		if nxt == 0 {
			if ac.num_states >= MAX_AC_STATES {
				return false
			}
			nxt = ac.num_states
			ac.num_states += 1
			ac.next[state][d] = u16(nxt)
		}
		state = nxt
	}
	if is_forbidden {
		ac.forbidden[state] = true
	} else {
		ac.required_msk[state] |= req_bit
	}
	return true
}

// Build complete Aho-Corasick failure automaton and compiled DFA goto table.
ac_build :: proc "contextless" (ac: ^AhoCorasick) {
	head := 0
	tail := 0
	ac.fail[0] = 0
	for c := 0; c < ac.alphabet; c += 1 {
		nxt := ac.next[0][c]
		if nxt != 0 {
			ac.fail[nxt] = 0
			ac.bfs_queue[tail] = nxt
			tail += 1
		}
	}

	for head < tail {
		u := int(ac.bfs_queue[head])
		head += 1
		f := int(ac.fail[u])
		// Propagate terminal forbidden/required attributes along failure links
		if ac.forbidden[f] {
			ac.forbidden[u] = true
		}
		ac.required_msk[u] |= ac.required_msk[f]

		for c := 0; c < ac.alphabet; c += 1 {
			v := int(ac.next[u][c])
			if v != 0 {
				ac.fail[v] = ac.next[f][c]
				ac.bfs_queue[tail] = u16(v)
				tail += 1
			} else {
				ac.next[u][c] = ac.next[f][c]
			}
		}
	}
}

// Check if a raw digit sequence hits any forbidden pattern (used by naive oracle).
ac_matches_forbidden :: proc "contextless" (ac: ^AhoCorasick, digits: []u8) -> bool {
	s := 0
	for i := 0; i < len(digits); i += 1 {
		s = int(ac.next[s][digits[i]])
		if ac.forbidden[s] {
			return true
		}
	}
	return false
}
