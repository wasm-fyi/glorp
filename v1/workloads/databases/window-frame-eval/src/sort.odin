package main

row_less_eq :: proc "contextless" (a, b: Row) -> bool {
	if a.partition_key != b.partition_key {
		return a.partition_key < b.partition_key
	}
	if a.order_key != b.order_key {
		return a.order_key < b.order_key
	}
	return a.row_id <= b.row_id
}

// Bottom-up iterative stable merge sort on rows[0..<n]
stable_sort_rows :: proc "contextless" (rows: []Row, scratch: []Row) {
	n := len(rows)
	if n <= 1 do return

	width := 1
	for width < n {
		left := 0
		for left < n {
			mid := left + width
			if mid > n do mid = n
			right := left + 2 * width
			if right > n do right = n

			i := left
			j := mid
			k := left
			for i < mid && j < right {
				if row_less_eq(rows[i], rows[j]) {
					scratch[k] = rows[i]
					i += 1
				} else {
					scratch[k] = rows[j]
					j += 1
				}
				k += 1
			}
			for i < mid {
				scratch[k] = rows[i]
				i += 1
				k += 1
			}
			for j < right {
				scratch[k] = rows[j]
				j += 1
				k += 1
			}
			left += 2 * width
		}
		for idx in 0 ..< n {
			rows[idx] = scratch[idx]
		}
		width *= 2
	}
}
