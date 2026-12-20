package main

occ_can_place :: proc "contextless" (g: ^GridEngine, col, row, cspan, rspan: i32) -> bool {
	if col < 0 || row < 0 || col + cspan > MAX_TRACKS || row + rspan > MAX_OCC_ROWS {
		return false
	}
	mask := ((u64(1) << u32(cspan)) - 1) << u32(col)
	for r := row; r < row + rspan; r += 1 {
		if (g.occ[r] & mask) != 0 {
			return false
		}
	}
	return true
}

occ_mark :: proc "contextless" (g: ^GridEngine, col, row, cspan, rspan: i32) {
	mask := ((u64(1) << u32(cspan)) - 1) << u32(col)
	for r := row; r < row + rspan; r += 1 {
		g.occ[r] |= mask
	}
	if col + cspan > g.num_cols {
		for c := g.num_cols; c < col + cspan; c += 1 {
			g.cols[c].spec = g.auto_col_spec
		}
		g.num_cols = col + cspan
	}
	if row + rspan > g.num_rows {
		for r := g.num_rows; r < row + rspan; r += 1 {
			g.rows[r].spec = g.auto_row_spec
		}
		g.num_rows = row + rspan
	}
}

place_grid_items :: proc "contextless" (g: ^GridEngine) -> bool {
	for r := 0; r < MAX_OCC_ROWS; r += 1 {
		g.occ[r] = 0
	}
	g.num_cols = g.explicit_cols
	g.num_rows = g.explicit_rows

	// Pass 1: Definite row AND definite column
	for i := i32(0); i < g.num_items; i += 1 {
		it := &g.items[i]
		if it.def_col >= 0 && it.def_row >= 0 {
			it.col = it.def_col
			it.row = it.def_row
			occ_mark(g, it.col, it.row, it.col_span, it.row_span)
		}
	}

	// Pass 2: Definite major-axis (row when row-flow, col when col-flow), auto minor-axis
	cursor_row: i32 = 0
	cursor_col: i32 = 0
	for i := i32(0); i < g.num_items; i += 1 {
		it := &g.items[i]
		if it.def_col >= 0 && it.def_row >= 0 {
			continue
		}
		if !g.col_flow && it.def_row >= 0 {
			c: i32 = 0 if g.dense else (cursor_col if it.def_row == cursor_row else 0)
			placed := false
			for c + it.col_span <= MAX_TRACKS {
				if occ_can_place(g, c, it.def_row, it.col_span, it.row_span) {
					it.col = c
					it.row = it.def_row
					occ_mark(g, it.col, it.row, it.col_span, it.row_span)
					cursor_row = it.def_row
					cursor_col = c + it.col_span
					placed = true
					break
				}
				c += 1
			}
			if !placed { return false }
		} else if g.col_flow && it.def_col >= 0 {
			r: i32 = 0 if g.dense else (cursor_row if it.def_col == cursor_col else 0)
			placed := false
			for r + it.row_span <= MAX_OCC_ROWS {
				if occ_can_place(g, it.def_col, r, it.col_span, it.row_span) {
					it.col = it.def_col
					it.row = r
					occ_mark(g, it.col, it.row, it.col_span, it.row_span)
					cursor_col = it.def_col
					cursor_row = r + it.row_span
					placed = true
					break
				}
				r += 1
			}
			if !placed { return false }
		}
	}

	// Pass 3: Auto-placement for remaining items (both auto or definite minor-axis only)
	cursor_row = 0
	cursor_col = 0
	for i := i32(0); i < g.num_items; i += 1 {
		it := &g.items[i]
		if (it.def_col >= 0 && it.def_row >= 0) || (!g.col_flow && it.def_row >= 0) || (g.col_flow && it.def_col >= 0) {
			continue
		}
		if !g.col_flow {
			if g.dense {
				cursor_row = 0
				cursor_col = 0
			}
			if it.def_col >= 0 {
				r := cursor_row
				if it.def_col < cursor_col && !g.dense {
					r += 1
				}
				placed := false
				for r + it.row_span <= MAX_OCC_ROWS {
					if occ_can_place(g, it.def_col, r, it.col_span, it.row_span) {
						it.col = it.def_col
						it.row = r
						occ_mark(g, it.col, it.row, it.col_span, it.row_span)
						cursor_row = r
						cursor_col = it.def_col + it.col_span
						placed = true
						break
					}
					r += 1
				}
				if !placed { return false }
			} else {
				cols_limit := g.num_cols
				if it.col_span > cols_limit { cols_limit = it.col_span }
				r := cursor_row
				c := cursor_col
				placed := false
				for r + it.row_span <= MAX_OCC_ROWS {
					for c + it.col_span <= cols_limit {
						if occ_can_place(g, c, r, it.col_span, it.row_span) {
							it.col = c
							it.row = r
							occ_mark(g, it.col, it.row, it.col_span, it.row_span)
							cursor_row = r
							cursor_col = c + it.col_span
							placed = true
							break
						}
						c += 1
					}
					if placed { break }
					c = 0
					r += 1
				}
				if !placed { return false }
			}
		} else {
			if g.dense {
				cursor_row = 0
				cursor_col = 0
			}
			rows_limit := g.num_rows
			if it.row_span > rows_limit { rows_limit = it.row_span }
			c := cursor_col
			r := cursor_row
			placed := false
			for c + it.col_span <= MAX_TRACKS {
				for r + it.row_span <= rows_limit {
					if occ_can_place(g, c, r, it.col_span, it.row_span) {
						it.col = c
						it.row = r
						occ_mark(g, it.col, it.row, it.col_span, it.row_span)
						cursor_col = c
						cursor_row = r + it.row_span
						placed = true
						break
					}
					r += 1
				}
				if placed { break }
				r = 0
				c += 1
			}
			if !placed { return false }
		}
	}
	return true
}
