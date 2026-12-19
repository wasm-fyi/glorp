package main

MAX_K :: 16
BAND_WIDTH :: 2 * MAX_K + 1
MAX_SEQ :: 192

g_band_a: [BAND_WIDTH]i32
g_band_b: [BAND_WIDTH]i32
g_full_dp_prev: [MAX_SEQ + 1]i32
g_full_dp_curr: [MAX_SEQ + 1]i32

// Ukkonen O(kn) banded diagonal edit distance check.
// Returns (dist, rows_eval). If edit distance > k, dist is -1.
ukkonen_banded_edit :: proc "contextless" (
	a: [^]u8, m: i32,
	b: [^]u8, n: i32,
	k: i32,
) -> (i32, i32) {
	diff := m - n
	if diff < 0 do diff = -diff
	if diff > k {
		return -1, 0
	}

	w := 2 * k + 1
	inf := k + 1

	for d: i32 = 0; d < w; d += 1 {
		g_band_a[d] = inf
		g_band_b[d] = inf
	}

	// Row 0: j in [0 .. min(n, k)]
	lim0 := n < k ? n : k
	for j: i32 = 0; j <= lim0; j += 1 {
		g_band_a[j + k] = j
	}

	prev: [^]i32 = &g_band_a[0]
	curr: [^]i32 = &g_band_b[0]

	for i: i32 = 1; i <= m; i += 1 {
		for d: i32 = 0; d < w; d += 1 {
			curr[d] = inf
		}

		j_lo := i - k
		if j_lo < 0 do j_lo = 0
		j_hi := i + k
		if j_hi > n do j_hi = n

		row_min := inf
		j_start := j_lo
		if j_lo == 0 {
			curr[k - i] = i
			if i < row_min do row_min = i
			j_start = 1
		}

		ai := a[i - 1]
		for j := j_start; j <= j_hi; j += 1 {
			d := j - i + k
			sub_cost: i32 = ai == b[j - 1] ? 0 : 1
			best := prev[d] + sub_cost

			if d + 1 < w {
				del := prev[d + 1] + 1
				if del < best do best = del
			}
			if d > 0 {
				ins := curr[d - 1] + 1
				if ins < best do best = ins
			}

			curr[d] = best
			if best < row_min do row_min = best
		}

		tmp := prev
		prev = curr
		curr = tmp

		if row_min > k {
			return -1, i
		}
	}

	final_d := n - m + k
	if final_d < 0 || final_d >= w {
		return -1, m
	}
	ans := prev[final_d]
	if ans > k {
		return -1, m
	}
	return ans, m
}

// Exact O(mn) Levenshtein edit distance oracle for verification
full_levenshtein_edit :: proc "contextless" (a: [^]u8, m: i32, b: [^]u8, n: i32) -> i32 {
	for j: i32 = 0; j <= n; j += 1 {
		g_full_dp_prev[j] = j
	}
	for i: i32 = 1; i <= m; i += 1 {
		g_full_dp_curr[0] = i
		ai := a[i - 1]
		for j: i32 = 1; j <= n; j += 1 {
			cost: i32 = ai == b[j - 1] ? 0 : 1
			best := g_full_dp_prev[j - 1] + cost
			del := g_full_dp_prev[j] + 1
			ins := g_full_dp_curr[j - 1] + 1
			if del < best do best = del
			if ins < best do best = ins
			g_full_dp_curr[j] = best
		}
		for j: i32 = 0; j <= n; j += 1 {
			g_full_dp_prev[j] = g_full_dp_curr[j]
		}
	}
	return g_full_dp_prev[n]
}
