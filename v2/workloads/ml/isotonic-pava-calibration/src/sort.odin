package main

CalibSample :: struct {
	score:    f32,
	target:   f32,
	weight:   f32,
	orig_idx: u32,
}

sample_less :: proc "contextless" (a, b: CalibSample) -> bool {
	if a.score < b.score {
		return true
	}
	if a.score > b.score {
		return false
	}
	return a.orig_idx < b.orig_idx
}

// Bottom-up O(N log N) merge sort ordering calibration samples by score ascending.
merge_sort_samples :: proc "contextless" (items: []CalibSample, tmp: []CalibSample) {
	n := len(items)
	if n <= 1 {
		return
	}

	width := 1
	for width < n {
		left := 0
		for left < n {
			mid := left + width
			if mid > n {
				mid = n
			}
			right := left + 2 * width
			if right > n {
				right = n
			}

			i := left
			j := mid
			k := left
			for i < mid && j < right {
				if sample_less(items[i], items[j]) {
					tmp[k] = items[i]
					i += 1
				} else {
					tmp[k] = items[j]
					j += 1
				}
				k += 1
			}
			for i < mid {
				tmp[k] = items[i]
				i += 1
				k += 1
			}
			for j < right {
				tmp[k] = items[j]
				j += 1
				k += 1
			}
			left += 2 * width
		}

		for idx := 0; idx < n; idx += 1 {
			items[idx] = tmp[idx]
		}
		width *= 2
	}
}
