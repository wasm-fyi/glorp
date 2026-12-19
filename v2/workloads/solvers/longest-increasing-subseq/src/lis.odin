package main

import "core:simd"

MAX_N :: 4096

I32x4 :: #simd[4]i32
U32x4 :: #simd[4]u32

Envelope :: struct {
	w: i32,
	h: i32,
}

LisWorkspace :: struct {
	tail_val: [MAX_N]i32,
	tail_idx: [MAX_N]i32,
	parent:   [MAX_N]i32,
	out_idx:  [MAX_N]i32,
	fwd_len:  [MAX_N]i32,
	bwd_len:  [MAX_N]i32,
	tmp_env:  [MAX_N]Envelope,
}

// O(n log n) Patience-sorting strictly increasing subsequence with parent reconstruction.
// Returns length L and fills ws.out_idx[0..<L] with strictly increasing source indices.
lis_strict_nlogn :: proc "contextless" (ws: ^LisWorkspace, arr: []i32) -> int {
	n := len(arr)
	if n == 0 {
		return 0
	}
	length := 0
	for i := 0; i < n; i += 1 {
		x := arr[i]
		// Lower bound in tail_val[0..<length]
		lo := 0
		hi := length
		for lo < hi {
			mid := lo + ((hi - lo) >> 1)
			if ws.tail_val[mid] < x {
				lo = mid + 1
			} else {
				hi = mid
			}
		}
		ws.tail_val[lo] = x
		ws.tail_idx[lo] = i32(i)
		ws.parent[i] = ws.tail_idx[lo - 1] if lo > 0 else -1
		if lo == length {
			length += 1
		}
	}

	// Reconstruct indices in forward order
	cur := ws.tail_idx[length - 1]
	for k := length - 1; k >= 0; k -= 1 {
		ws.out_idx[k] = cur
		cur = ws.parent[cur]
	}
	return length
}

// Compute prefix LIS length ending at every position i (used for bitonic subsequence).
lis_prefix_lengths :: proc "contextless" (ws: ^LisWorkspace, arr: []i32, out_len: []i32) {
	n := len(arr)
	length := 0
	for i := 0; i < n; i += 1 {
		x := arr[i]
		lo := 0
		hi := length
		for lo < hi {
			mid := lo + ((hi - lo) >> 1)
			if ws.tail_val[mid] < x {
				lo = mid + 1
			} else {
				hi = mid
			}
		}
		ws.tail_val[lo] = x
		out_len[i] = i32(lo + 1)
		if lo == length {
			length += 1
		}
	}
}

// Longest bitonic subsequence length (strictly increasing then strictly decreasing) in O(n log n).
longest_bitonic_nlogn :: proc "contextless" (ws: ^LisWorkspace, arr: []i32) -> int {
	n := len(arr)
	if n == 0 {
		return 0
	}
	lis_prefix_lengths(ws, arr, ws.fwd_len[:n])

	// Reverse pass into tail_val directly
	length := 0
	for i := n - 1; i >= 0; i -= 1 {
		x := arr[i]
		lo := 0
		hi := length
		for lo < hi {
			mid := lo + ((hi - lo) >> 1)
			if ws.tail_val[mid] < x {
				lo = mid + 1
			} else {
				hi = mid
			}
		}
		ws.tail_val[lo] = x
		ws.bwd_len[i] = i32(lo + 1)
		if lo == length {
			length += 1
		}
	}

	// SIMD128 4-lane max over fwd_len[i] + bwd_len[i] - 1
	ones := I32x4{1, 1, 1, 1}
	best_vec := I32x4{0, 0, 0, 0}
	i := 0
	for ; i + 4 <= n; i += 4 {
		vf := I32x4{ws.fwd_len[i], ws.fwd_len[i + 1], ws.fwd_len[i + 2], ws.fwd_len[i + 3]}
		vb := I32x4{ws.bwd_len[i], ws.bwd_len[i + 1], ws.bwd_len[i + 2], ws.bwd_len[i + 3]}
		v := vf + vb - ones
		best_vec = simd.max(best_vec, v)
	}
	b_arr := simd.to_array(best_vec)
	best := int(b_arr[0])
	if int(b_arr[1]) > best { best = int(b_arr[1]) }
	if int(b_arr[2]) > best { best = int(b_arr[2]) }
	if int(b_arr[3]) > best { best = int(b_arr[3]) }
	for ; i < n; i += 1 {
		v := int(ws.fwd_len[i] + ws.bwd_len[i] - 1)
		if v > best {
			best = v
		}
	}
	return best
}

// Bottom-up merge sort for 2D envelopes: w ascending, h descending on tie.
env_less :: proc "contextless" (a: Envelope, b: Envelope) -> bool {
	if a.w != b.w {
		return a.w < b.w
	}
	return a.h > b.h
}

sort_envelopes :: proc "contextless" (ws: ^LisWorkspace, env: []Envelope) {
	n := len(env)
	if n <= 1 {
		return
	}
	width := 1
	for width < n {
		for start := 0; start < n; start += 2 * width {
			mid := start + width
			if mid > n { mid = n }
			end := start + 2 * width
			if end > n { end = n }
			l := start
			r := mid
			k := start
			for l < mid && r < end {
				if env_less(env[l], env[r]) {
					ws.tmp_env[k] = env[l]
					l += 1
				} else {
					ws.tmp_env[k] = env[r]
					r += 1
				}
				k += 1
			}
			for l < mid {
				ws.tmp_env[k] = env[l]
				l += 1
				k += 1
			}
			for r < end {
				ws.tmp_env[k] = env[r]
				r += 1
				k += 1
			}
			for p := start; p < end; p += 1 {
				env[p] = ws.tmp_env[p]
			}
		}
		width *= 2
	}
}

// 2D Russian-doll envelopes: returns max nested chain length and fills ws.out_idx[0..<L]
// with indices into the sorted `env` slice.
russian_doll_2d :: proc "contextless" (ws: ^LisWorkspace, env: []Envelope, heights_scratch: []i32) -> int {
	n := len(env)
	sort_envelopes(ws, env)
	for i := 0; i < n; i += 1 {
		heights_scratch[i] = env[i].h
	}
	return lis_strict_nlogn(ws, heights_scratch[:n])
}

// O(n^2) DP oracle for LIS on small sequences
lis_oracle_n2 :: proc "contextless" (arr: []i32, dp: []i32) -> int {
	n := len(arr)
	best := 0
	for i := 0; i < n; i += 1 {
		dp[i] = 1
		for j := 0; j < i; j += 1 {
			if arr[j] < arr[i] && dp[j] + 1 > dp[i] {
				dp[i] = dp[j] + 1
			}
		}
		if int(dp[i]) > best {
			best = int(dp[i])
		}
	}
	return best
}
