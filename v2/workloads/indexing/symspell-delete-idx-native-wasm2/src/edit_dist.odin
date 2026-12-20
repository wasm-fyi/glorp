package main

// Optimal String Alignment (restricted Damerau-Levenshtein) distance with early exit if > max_dist.
damerau_levenshtein :: proc "contextless" (a: []u8, b: []u8, max_dist: int) -> int {
	la := len(a)
	lb := len(b)
	diff := la - lb
	if diff < 0 do diff = -diff
	if diff > max_dist do return max_dist + 1

	if la == 0 do return lb
	if lb == 0 do return la

	// Max word length supported in dictionary/queries is 32
	if la > 32 || lb > 32 do return max_dist + 1

	d0: [33]int
	d1: [33]int
	d2: [33]int

	for j := 0; j <= lb; j += 1 {
		d1[j] = j
	}

	for i := 1; i <= la; i += 1 {
		d2[0] = i
		row_min := d2[0]
		ca := a[i - 1]
		for j := 1; j <= lb; j += 1 {
			cb := b[j - 1]
			cost := 0 if ca == cb else 1
			del_c := d1[j] + 1
			ins_c := d2[j - 1] + 1
			sub_c := d1[j - 1] + cost

			best := del_c
			if ins_c < best do best = ins_c
			if sub_c < best do best = sub_c

			if i > 1 && j > 1 && ca == b[j - 2] && a[i - 2] == cb {
				trans_c := d0[j - 2] + 1
				if trans_c < best do best = trans_c
			}
			d2[j] = best
			if best < row_min do row_min = best
		}
		if row_min > max_dist {
			// Still check if a transposition on the next row could reduce?
			// Note: in OSA, row_min can decrease by at most 0 across rows except via transposition,
			// so only early-exit conservatively when row_min > max_dist + 1.
			if row_min > max_dist + 1 do return max_dist + 1
		}
		for j := 0; j <= lb; j += 1 {
			d0[j] = d1[j]
			d1[j] = d2[j]
		}
	}

	res := d1[lb]
	if res > max_dist do return max_dist + 1
	return res
}
