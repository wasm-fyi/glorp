package main

import "core:simd"

F32x4 :: #simd[4]f32

PavaBlock :: struct {
	sum_w:     f32,
	sum_wy:    f32,
	value:     f32,
	min_score: f32,
	max_score: f32,
	count:     u32,
}

// Pool Adjacent Violators Algorithm (PAVA) in O(N) over sorted samples.
// Maintains a stack of monotonic blocks pooling weights and weighted targets
// whenever adjacent blocks violate non-decreasing empirical probability.
pava_fit :: proc "contextless" (
	sorted: []CalibSample,
	blocks: []PavaBlock,
	calibrated: []f32,
) -> int {
	n := len(sorted)
	top := 0

	for i := 0; i < n; i += 1 {
		s := sorted[i]
		w := s.weight
		wy := w * s.target
		blocks[top] = PavaBlock{
			sum_w     = w,
			sum_wy    = wy,
			value     = wy / w,
			min_score = s.score,
			max_score = s.score,
			count     = 1,
		}
		top += 1

		// Pool adjacent violators while previous block probability > current block probability
		for top >= 2 {
			prev := &blocks[top - 2]
			curr := &blocks[top - 1]
			if prev.value <= curr.value {
				break
			}
			prev.sum_w += curr.sum_w
			prev.sum_wy += curr.sum_wy
			prev.value = prev.sum_wy / prev.sum_w
			prev.max_score = curr.max_score
			prev.count += curr.count
			top -= 1
		}
	}

	// Materialize calibrated probability for every sorted sample
	pos := 0
	for b := 0; b < top; b += 1 {
		val := blocks[b].value
		cnt := int(blocks[b].count)
		for k := 0; k < cnt; k += 1 {
			calibrated[pos] = val
			pos += 1
		}
	}

	return top
}

// Evaluate calibrated piecewise-step/interpolated isotonic curve via O(log B) binary search.
pava_predict_batch :: proc "contextless" (
	blocks: []PavaBlock,
	n_blocks: int,
	scores: []f32,
	out_probs: []f32,
) {
	if n_blocks <= 0 {
		return
	}
	for i := 0; i < len(scores); i += 1 {
		x := scores[i]
		if x <= blocks[0].max_score {
			out_probs[i] = blocks[0].value
			continue
		}
		if x >= blocks[n_blocks - 1].min_score {
			out_probs[i] = blocks[n_blocks - 1].value
			continue
		}

		lo := 0
		hi := n_blocks - 1
		for lo < hi {
			mid := (lo + hi) >> 1
			if blocks[mid].max_score < x {
				lo = mid + 1
			} else {
				hi = mid
			}
		}

		if lo > 0 && x < blocks[lo].min_score {
			x0 := blocks[lo - 1].max_score
			x1 := blocks[lo].min_score
			span := x1 - x0
			if span > 1e-6 {
				t := (x - x0) / span
				out_probs[i] = blocks[lo - 1].value + t * (blocks[lo].value - blocks[lo - 1].value)
				continue
			}
		}
		out_probs[i] = blocks[lo].value
	}
}

// SIMD128 weighted Brier score = sum(w * (pred - target)^2) / sum(w).
compute_brier_simd :: proc "contextless" (preds: []f32, targets: []f32, weights: []f32) -> f32 {
	n := len(preds)
	acc_err := F32x4{0, 0, 0, 0}
	acc_w := F32x4{0, 0, 0, 0}

	i := 0
	for ; i + 4 <= n; i += 4 {
		vp := F32x4{preds[i], preds[i + 1], preds[i + 2], preds[i + 3]}
		vt := F32x4{targets[i], targets[i + 1], targets[i + 2], targets[i + 3]}
		vw := F32x4{weights[i], weights[i + 1], weights[i + 2], weights[i + 3]}
		diff := vp - vt
		acc_err += vw * diff * diff
		acc_w += vw
	}

	err_arr := simd.to_array(acc_err)
	w_arr := simd.to_array(acc_w)
	total_err := err_arr[0] + err_arr[1] + err_arr[2] + err_arr[3]
	total_w := w_arr[0] + w_arr[1] + w_arr[2] + w_arr[3]

	for ; i < n; i += 1 {
		d := preds[i] - targets[i]
		w := weights[i]
		total_err += w * d * d
		total_w += w
	}

	if total_w <= 0.0 {
		return 0.0
	}
	return total_err / total_w
}
