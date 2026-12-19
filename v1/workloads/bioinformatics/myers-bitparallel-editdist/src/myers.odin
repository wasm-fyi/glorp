package main

base_idx :: proc "contextless" (b: u8) -> u32 {
	switch b {
	case 'A': return 0
	case 'C': return 1
	case 'G': return 2
	case 'T': return 3
	case:     return 0
	}
}

// Myers 1999 64-bit bit-parallel global Levenshtein edit distance (1 <= m <= 64).
myers_global_edit_distance :: proc "contextless" (pat: []u8, text: []u8) -> u32 {
	m := u32(len(pat))
	n := u32(len(text))
	if m == 0 do return n
	if n == 0 do return m

	peq: [4]u64
	for i: u32 = 0; i < m; i += 1 {
		peq[base_idx(pat[i])] |= (u64(1) << i)
	}

	pv: u64 = ~u64(0)
	mv: u64 = 0
	score: u32 = m
	top_bit: u64 = u64(1) << (m - 1)

	for j: u32 = 0; j < n; j += 1 {
		eq := peq[base_idx(text[j])]
		xv := eq | mv
		xh := (((eq & pv) + pv) ~ pv) | eq

		ph := mv | ~(xh | pv)
		mh := pv & xh

		if (ph & top_bit) != 0 {
			score += 1
		} else if (mh & top_bit) != 0 {
			score -= 1
		}

		ph = (ph << 1) | 1
		mh = mh << 1
		pv = mh | ~(xv | ph)
		mv = ph & xv
	}

	return score
}

// Myers semi-global approximate matching: minimum edit distance of pat[0..m-1]
// against any substring ending in text[0..n-1], returning (min_dist, best_end_pos).
myers_semiglobal_match :: proc "contextless" (pat: []u8, text: []u8) -> (u32, u32) {
	m := u32(len(pat))
	n := u32(len(text))
	if m == 0 do return 0, 0

	peq: [4]u64
	for i: u32 = 0; i < m; i += 1 {
		peq[base_idx(pat[i])] |= (u64(1) << i)
	}

	pv: u64 = ~u64(0)
	mv: u64 = 0
	score: u32 = m
	best_dist: u32 = m
	best_end: u32 = 0
	top_bit: u64 = u64(1) << (m - 1)

	for j: u32 = 0; j < n; j += 1 {
		eq := peq[base_idx(text[j])]
		xv := eq | mv
		xh := (((eq & pv) + pv) ~ pv) | eq

		ph := mv | ~(xh | pv)
		mh := pv & xh

		if (ph & top_bit) != 0 {
			score += 1
		} else if (mh & top_bit) != 0 {
			score -= 1
		}

		if score < best_dist {
			best_dist = score
			best_end = j + 1
		}

		ph = ph << 1
		mh = mh << 1
		pv = mh | ~(xv | ph)
		mv = ph & xv
	}

	return best_dist, best_end
}

// Classic O(m*n) Wagner-Fischer reference DP for invariant checking (max 64x128).
wagner_fischer_ref :: proc "contextless" (pat: []u8, text: []u8) -> u32 {
	m := len(pat)
	n := len(text)
	if m == 0 do return u32(n)
	if n == 0 do return u32(m)

	prev: [129]u32
	curr: [129]u32
	for j := 0; j <= n; j += 1 {
		prev[j] = u32(j)
	}
	for i := 1; i <= m; i += 1 {
		curr[0] = u32(i)
		for j := 1; j <= n; j += 1 {
			sub := prev[j - 1] + (0 if pat[i - 1] == text[j - 1] else 1)
			del := prev[j] + 1
			ins := curr[j - 1] + 1
			best := sub
			if del < best do best = del
			if ins < best do best = ins
			curr[j] = best
		}
		for j := 0; j <= n; j += 1 {
			prev[j] = curr[j]
		}
	}
	return prev[n]
}
