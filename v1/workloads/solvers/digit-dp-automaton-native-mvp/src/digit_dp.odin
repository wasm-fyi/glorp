package main

import "core:simd"

MAX_DIGITS :: 128
MAX_MOD_SUM :: 11
MAX_REQ_MASKS :: 4

U64x2 :: #simd[2]u64
U32x4 :: #simd[4]u32

MOD1 :: u64(1_000_000_007)
MOD2 :: u64(998_244_353)

// Dual-modulus DP cell stored as 2x u64 SIMD vector for simultaneous verification
// against two independent prime moduli.
DpPair :: struct {
	v: U64x2,
}

dp_zero :: proc "contextless" () -> U64x2 {
	return U64x2{0, 0}
}

dp_add_mod :: proc "contextless" (a: U64x2, b: U64x2) -> U64x2 {
	s := a + b
	x0 := simd.extract(s, 0)
	x1 := simd.extract(s, 1)
	if x0 >= MOD1 {
		x0 -= MOD1
	}
	if x1 >= MOD2 {
		x1 -= MOD2
	}
	return U64x2{x0, x1}
}

DpWorkspace :: struct {
	// cur/nxt indexed by [ac_state * 2 + tight] -> U64x2 (for simple mode)
	// and [ac_state * MAX_MOD_SUM * 2 + rem * 2 + tight] for modular sum mode.
	cur_simple: [MAX_AC_STATES * 2]U64x2,
	nxt_simple: [MAX_AC_STATES * 2]U64x2,
	cur_mod:    [MAX_AC_STATES * MAX_MOD_SUM * MAX_REQ_MASKS * 2]U64x2,
	nxt_mod:    [MAX_AC_STATES * MAX_MOD_SUM * MAX_REQ_MASKS * 2]U64x2,
}

// Counts numbers in [0, bound_digits] avoiding all forbidden AC patterns,
// returning dual-modulus (MOD1, MOD2) counts. Leading zeros do not advance the AC automaton.
count_avoiding_up_to :: proc "contextless" (
	ws: ^DpWorkspace,
	ac: ^AhoCorasick,
	bound_digits: []u8,
) -> (u64, u64) {
	n := len(bound_digits)
	states := ac.num_states
	for i := 0; i < states * 2; i += 1 {
		ws.cur_simple[i] = dp_zero()
	}
	// Start before first digit: state 0, tight = 1, started = 0 handled separately.
	// We fold started=0 directly: at each position pos, staying all-zeros adds 1
	// to any nonzero first digit from state 0.
	// Keep explicit zero-prefix tight flag separately for clarity & exactness.
	zero_tight := true

	for pos := 0; pos < n; pos += 1 {
		lim := int(bound_digits[pos])
		for i := 0; i < states * 2; i += 1 {
			ws.nxt_simple[i] = dp_zero()
		}

		// 1. Transitions from already-started states
		for s := 0; s < states; s += 1 {
			if ac.forbidden[s] {
				continue
			}
			for tight := 0; tight < 2; tight += 1 {
				ways := ws.cur_simple[s * 2 + tight]
				arr := simd.to_array(ways)
				if arr[0] == 0 && arr[1] == 0 {
					continue
				}
				max_d := lim if tight == 1 else (ac.alphabet - 1)
				for d := 0; d <= max_d; d += 1 {
					ns := int(ac.next[s][d])
					if ac.forbidden[ns] {
						continue
					}
					nt := 1 if (tight == 1 && d == lim) else 0
					idx := ns * 2 + nt
					ws.nxt_simple[idx] = dp_add_mod(ws.nxt_simple[idx], ways)
				}
			}
		}

		// 2. Starting a new number at position `pos` with nonzero digit d >= 1
		// (the all-zeros prefix was tight iff zero_tight is still true).
		one := U64x2{1, 1}
		max_start := lim if zero_tight else (ac.alphabet - 1)
		for d := 1; d <= max_start; d += 1 {
			ns := int(ac.next[0][d])
			if ac.forbidden[ns] {
				continue
			}
			nt := 1 if (zero_tight && d == lim) else 0
			idx := ns * 2 + nt
			ws.nxt_simple[idx] = dp_add_mod(ws.nxt_simple[idx], one)
		}
		if lim != 0 {
			zero_tight = false
		}

		for i := 0; i < states * 2; i += 1 {
			ws.cur_simple[i] = ws.nxt_simple[i]
		}
	}

	// Sum all non-forbidden states + 1 for the integer 0 (unless "0" itself is forbidden,
	// though AC only checks positive numbers for leading-zero-free patterns; 0 has digit [0]).
	total := U64x2{0, 0}
	if !ac.forbidden[int(ac.next[0][0])] {
		total = dp_add_mod(total, U64x2{1, 1})
	}
	for s := 0; s < states; s += 1 {
		if ac.forbidden[s] {
			continue
		}
		total = dp_add_mod(total, ws.cur_simple[s * 2 + 0])
		total = dp_add_mod(total, ws.cur_simple[s * 2 + 1])
	}
	return simd.extract(total, 0), simd.extract(total, 1)
}

// Extended digit DP: counts integers in [0, bound] avoiding forbidden patterns,
// requiring ALL bits in `req_target` (up to 2 patterns -> mask 0..3), and having
// digit_sum % mod_k == target_rem.
count_constrained_up_to :: proc "contextless" (
	ws: ^DpWorkspace,
	ac: ^AhoCorasick,
	bound_digits: []u8,
	mod_k: int,
	target_rem: int,
	req_target: u32,
) -> (u64, u64) {
	n := len(bound_digits)
	states := ac.num_states
	num_req := int(req_target) + 1
	stride_rem := num_req * 2
	stride_state := mod_k * stride_rem
	total_slots := states * stride_state

	for i := 0; i < total_slots; i += 1 {
		ws.cur_mod[i] = dp_zero()
	}

	zero_tight := true
	one := U64x2{1, 1}

	for pos := 0; pos < n; pos += 1 {
		lim := int(bound_digits[pos])
		for i := 0; i < total_slots; i += 1 {
			ws.nxt_mod[i] = dp_zero()
		}

		for s := 0; s < states; s += 1 {
			if ac.forbidden[s] {
				continue
			}
			base_s := s * stride_state
			for rem := 0; rem < mod_k; rem += 1 {
				base_r := base_s + rem * stride_rem
				for msk := 0; msk < num_req; msk += 1 {
					for tight := 0; tight < 2; tight += 1 {
						ways := ws.cur_mod[base_r + msk * 2 + tight]
						arr := simd.to_array(ways)
						if arr[0] == 0 && arr[1] == 0 {
							continue
						}
						max_d := lim if tight == 1 else (ac.alphabet - 1)
						for d := 0; d <= max_d; d += 1 {
							ns := int(ac.next[s][d])
							if ac.forbidden[ns] {
								continue
							}
							nrem := (rem + d) % mod_k
							nmsk := (msk | int(ac.required_msk[ns])) & int(req_target)
							nt := 1 if (tight == 1 && d == lim) else 0
							nidx := ns * stride_state + nrem * stride_rem + nmsk * 2 + nt
							ws.nxt_mod[nidx] = dp_add_mod(ws.nxt_mod[nidx], ways)
						}
					}
				}
			}
		}

		max_start := lim if zero_tight else (ac.alphabet - 1)
		for d := 1; d <= max_start; d += 1 {
			ns := int(ac.next[0][d])
			if ac.forbidden[ns] {
				continue
			}
			nrem := d % mod_k
			nmsk := int(ac.required_msk[ns]) & int(req_target)
			nt := 1 if (zero_tight && d == lim) else 0
			nidx := ns * stride_state + nrem * stride_rem + nmsk * 2 + nt
			ws.nxt_mod[nidx] = dp_add_mod(ws.nxt_mod[nidx], one)
		}
		if lim != 0 {
			zero_tight = false
		}

		for i := 0; i < total_slots; i += 1 {
			ws.cur_mod[i] = ws.nxt_mod[i]
		}
	}

	total := dp_zero()
	// Check integer 0
	if target_rem == 0 && !ac.forbidden[int(ac.next[0][0])] {
		m0 := ac.required_msk[int(ac.next[0][0])] & req_target
		if m0 == req_target {
			total = dp_add_mod(total, one)
		}
	}

	for s := 0; s < states; s += 1 {
		if ac.forbidden[s] {
			continue
		}
		base := s * stride_state + target_rem * stride_rem + int(req_target) * 2
		total = dp_add_mod(total, ws.cur_mod[base + 0])
		total = dp_add_mod(total, ws.cur_mod[base + 1])
	}
	return simd.extract(total, 0), simd.extract(total, 1)
}

// Subtract 1 from big-endian digit array in place; returns false if input was 0.
dec_digits :: proc "contextless" (digits: []u8, base: u8) -> bool {
	i := len(digits) - 1
	for i >= 0 {
		if digits[i] > 0 {
			digits[i] -= 1
			return true
		}
		digits[i] = base - 1
		i -= 1
	}
	return false
}

sub_mod :: proc "contextless" (a: u64, b: u64, mod_v: u64) -> u64 {
	return (a + mod_v - (b % mod_v)) % mod_v
}

// Count in [L, R] avoiding forbidden patterns.
count_range_avoiding :: proc "contextless" (
	ws: ^DpWorkspace,
	ac: ^AhoCorasick,
	l_digits: []u8,
	r_digits: []u8,
) -> (u64, u64) {
	r1, r2 := count_avoiding_up_to(ws, ac, r_digits)
	var_l: [MAX_DIGITS]u8
	for i := 0; i < len(l_digits); i += 1 {
		var_l[i] = l_digits[i]
	}
	if !dec_digits(var_l[:len(l_digits)], u8(ac.alphabet)) {
		return r1, r2
	}
	l1, l2 := count_avoiding_up_to(ws, ac, var_l[:len(l_digits)])
	return sub_mod(r1, l1, MOD1), sub_mod(r2, l2, MOD2)
}

count_range_constrained :: proc "contextless" (
	ws: ^DpWorkspace,
	ac: ^AhoCorasick,
	l_digits: []u8,
	r_digits: []u8,
	mod_k: int,
	target_rem: int,
	req_target: u32,
) -> (u64, u64) {
	r1, r2 := count_constrained_up_to(ws, ac, r_digits, mod_k, target_rem, req_target)
	var_l: [MAX_DIGITS]u8
	for i := 0; i < len(l_digits); i += 1 {
		var_l[i] = l_digits[i]
	}
	if !dec_digits(var_l[:len(l_digits)], u8(ac.alphabet)) {
		return r1, r2
	}
	l1, l2 := count_constrained_up_to(ws, ac, var_l[:len(l_digits)], mod_k, target_rem, req_target)
	return sub_mod(r1, l1, MOD1), sub_mod(r2, l2, MOD2)
}
