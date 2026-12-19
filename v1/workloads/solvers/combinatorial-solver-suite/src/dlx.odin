package main

DLX_MAX_COLS  :: 400
DLX_MAX_NODES :: 40960
DLX_MAX_DEPTH :: 128

Dlx_Solver :: struct {
	l:        [DLX_MAX_NODES]i32,
	r:        [DLX_MAX_NODES]i32,
	u:        [DLX_MAX_NODES]i32,
	d:        [DLX_MAX_NODES]i32,
	col:      [DLX_MAX_NODES]i32,
	row_id:   [DLX_MAX_NODES]i32,
	col_size: [DLX_MAX_COLS + 1]i32,

	num_primary:   i32,
	num_total_cols:i32,
	node_count:    i32,

	cur_sol:       [DLX_MAX_DEPTH]i32,
	first_sol:     [DLX_MAX_DEPTH]i32,
	first_sol_len: i32,
	solutions:     u32,
	sol_limit:     u32,
	sol_hash:      u64,
	nodes_visited: u32,
}

g_dlx: Dlx_Solver

dlx_init :: proc "contextless" (dx: ^Dlx_Solver, n_primary: i32, n_secondary: i32) {
	dx.num_primary = n_primary
	dx.num_total_cols = n_primary + n_secondary
	dx.node_count = dx.num_total_cols + 1
	dx.solutions = 0
	dx.first_sol_len = 0
	dx.sol_hash = FNV1A_OFFSET
	dx.nodes_visited = 0

	// Root header = 0; Primary columns = 1..n_primary linked in horizontal header ring
	for c: i32 = 0; c <= n_primary; c += 1 {
		dx.l[c] = (c == 0) ? n_primary : c - 1
		dx.r[c] = (c == n_primary) ? 0 : c + 1
		dx.u[c] = c
		dx.d[c] = c
		dx.col[c] = c
		dx.col_size[c] = 0
	}
	// Secondary columns = (n_primary+1)..(n_primary+n_secondary): self-linked horizontally
	for c: i32 = n_primary + 1; c <= dx.num_total_cols; c += 1 {
		dx.l[c] = c
		dx.r[c] = c
		dx.u[c] = c
		dx.d[c] = c
		dx.col[c] = c
		dx.col_size[c] = 0
	}
}

dlx_add_row :: proc "contextless" (dx: ^Dlx_Solver, rid: i32, cols: []i32) {
	if len(cols) == 0 do return
	if dx.node_count + i32(len(cols)) >= DLX_MAX_NODES do return
	first := dx.node_count
	for k := 0; k < len(cols); k += 1 {
		c := cols[k] // 1-indexed column
		idx := dx.node_count
		dx.node_count += 1

		dx.col[idx] = c
		dx.row_id[idx] = rid
		dx.col_size[c] += 1

		// Vertical link at bottom of column c
		dx.u[idx] = dx.u[c]
		dx.d[idx] = c
		dx.d[dx.u[c]] = idx
		dx.u[c] = idx

		// Horizontal ring for this row
		dx.l[idx] = (k == 0) ? (first + i32(len(cols)) - 1) : (idx - 1)
		dx.r[idx] = (k == len(cols) - 1) ? first : (idx + 1)
	}
}

dlx_cover :: proc "contextless" (dx: ^Dlx_Solver, c: i32) {
	dx.r[dx.l[c]] = dx.r[c]
	dx.l[dx.r[c]] = dx.l[c]
	for i := dx.d[c]; i != c; i = dx.d[i] {
		for j := dx.r[i]; j != i; j = dx.r[j] {
			dx.u[dx.d[j]] = dx.u[j]
			dx.d[dx.u[j]] = dx.d[j]
			dx.col_size[dx.col[j]] -= 1
		}
	}
}

dlx_uncover :: proc "contextless" (dx: ^Dlx_Solver, c: i32) {
	for i := dx.u[c]; i != c; i = dx.u[i] {
		for j := dx.l[i]; j != i; j = dx.l[j] {
			dx.col_size[dx.col[j]] += 1
			dx.u[dx.d[j]] = j
			dx.d[dx.u[j]] = j
		}
	}
	dx.r[dx.l[c]] = c
	dx.l[dx.r[c]] = c
}

dlx_search :: proc "contextless" (dx: ^Dlx_Solver, depth: i32) {
	if dx.solutions >= dx.sol_limit do return
	dx.nodes_visited += 1

	if dx.r[0] == 0 {
		dx.solutions += 1
		if dx.solutions == 1 {
			dx.first_sol_len = depth
			for i: i32 = 0; i < depth; i += 1 {
				dx.first_sol[i] = dx.cur_sol[i]
			}
		}
		// Order-independent solution fold
		s_sum: u64 = 0
		for i: i32 = 0; i < depth; i += 1 {
			s_sum += u64(u32(dx.cur_sol[i])) * 2654435761
		}
		dx.sol_hash = fnv1a_u64(dx.sol_hash, s_sum ~ u64(depth))
		return
	}

	// Choose primary column with minimum size (Knuth's S-heuristic / MRV)
	best_c := dx.r[0]
	best_sz := dx.col_size[best_c]
	for c := dx.r[best_c]; c != 0; c = dx.r[c] {
		sz := dx.col_size[c]
		if sz < best_sz {
			best_sz = sz
			best_c = c
			if sz <= 1 do break
		}
	}
	if best_sz == 0 do return

	dlx_cover(dx, best_c)
	for r := dx.d[best_c]; r != best_c; r = dx.d[r] {
		dx.cur_sol[depth] = dx.row_id[r]
		for j := dx.r[r]; j != r; j = dx.r[j] {
			dlx_cover(dx, dx.col[j])
		}
		dlx_search(dx, depth + 1)
		for j := dx.l[r]; j != r; j = dx.l[j] {
			dlx_uncover(dx, dx.col[j])
		}
		if dx.solutions >= dx.sol_limit do break
	}
	dlx_uncover(dx, best_c)
}

// 1. Hard 9x9 Sudoku Solver & Verifier via DLX
solve_sudoku_dlx :: proc "contextless" (dx: ^Dlx_Solver, puzzle: [81]u8) -> (u64, bool) {
	dlx_init(dx, 324, 0)
	dx.sol_limit = 2 // prove uniqueness (must have exactly 1 solution!)

	cols: [4]i32
	for r: i32 = 0; r < 9; r += 1 {
		for c: i32 = 0; c < 9; c += 1 {
			given := i32(puzzle[r * 9 + c])
			d_lo: i32 = (given > 0) ? (given - 1) : 0
			d_hi: i32 = (given > 0) ? (given - 1) : 8
			box := (r / 3) * 3 + (c / 3)
			for d := d_lo; d <= d_hi; d += 1 {
				cols[0] = 1 + (r * 9 + c)
				cols[1] = 1 + 81 + (r * 9 + d)
				cols[2] = 1 + 162 + (c * 9 + d)
				cols[3] = 1 + 243 + (box * 9 + d)
				rid := (r * 9 + c) * 9 + d
				dlx_add_row(dx, rid, cols[:])
			}
		}
	}
	dlx_search(dx, 0)
	if dx.solutions != 1 || dx.first_sol_len != 81 do return 0, false

	// Reconstruct & verify grid against clues, rows, cols, and 3x3 boxes
	grid: [81]u8
	for i: i32 = 0; i < 81; i += 1 {
		rid := dx.first_sol[i]
		cell := rid / 9
		digit := u8((rid % 9) + 1)
		grid[cell] = digit
	}
	for i: i32 = 0; i < 81; i += 1 {
		if puzzle[i] != 0 && grid[i] != puzzle[i] do return 0, false
	}
	for k: i32 = 0; k < 9; k += 1 {
		rmask, cmask, bmask: u32 = 0, 0, 0
		br := (k / 3) * 3
		bc := (k % 3) * 3
		for j: i32 = 0; j < 9; j += 1 {
			rmask |= u32(1) << grid[k * 9 + j]
			cmask |= u32(1) << grid[j * 9 + k]
			bmask |= u32(1) << grid[(br + j / 3) * 9 + (bc + j % 3)]
		}
		if rmask != 0x3FE || cmask != 0x3FE || bmask != 0x3FE do return 0, false
	}

	h := FNV1A_OFFSET
	for i: i32 = 0; i < 81; i += 1 do h = fnv1a_i32(h, i32(grid[i]))
	h = fnv1a_u64(h, u64(dx.nodes_visited))
	return h, true
}

// 2. Pentomino 6x10 Tiling via DLX (all 12 free pentominoes, symmetry-broken on X)
Pentomino_Shape :: struct {
	cells: [5][2]i32,
}

solve_pentomino_6x10_dlx :: proc "contextless" (dx: ^Dlx_Solver) -> (u64, bool) {
	// Canonical coordinates of all 12 free pentominoes (0=F,1=I,2=L,3=N,4=P,5=T,6=U,7=V,8=W,9=X,10=Y,11=Z)
	shapes := [12]Pentomino_Shape{
		{{{0,1},{0,2},{1,0},{1,1},{2,1}}}, // F
		{{{0,0},{0,1},{0,2},{0,3},{0,4}}}, // I
		{{{0,0},{1,0},{2,0},{3,0},{3,1}}}, // L
		{{{0,1},{1,1},{2,0},{2,1},{3,0}}}, // N
		{{{0,0},{0,1},{1,0},{1,1},{2,0}}}, // P
		{{{0,0},{0,1},{0,2},{1,1},{2,1}}}, // T
		{{{0,0},{0,2},{1,0},{1,1},{1,2}}}, // U
		{{{0,0},{1,0},{2,0},{2,1},{2,2}}}, // V
		{{{0,0},{1,0},{1,1},{2,1},{2,2}}}, // W
		{{{0,1},{1,0},{1,1},{1,2},{2,1}}}, // X
		{{{0,1},{1,0},{1,1},{2,1},{3,1}}}, // Y
		{{{0,0},{0,1},{1,1},{2,1},{2,2}}}, // Z
	}

	dlx_init(dx, 72, 0) // 12 piece columns + 60 board cells (6 rows x 10 cols)
	dx.sol_limit = 16

	rid: i32 = 0
	for p: i32 = 0; p < 12; p += 1 {
		// Collect unique orientations among 8 dihedral symmetries
		uniq: [8][5][2]i32
		uniq_cnt: i32 = 0
		for sym: i32 = 0; sym < 8; sym += 1 {
			pts: [5][2]i32
			min_r: i32 = 100
			min_c: i32 = 100
			for k: i32 = 0; k < 5; k += 1 {
				r := shapes[p].cells[k][0]
				c := shapes[p].cells[k][1]
				if (sym & 4) != 0 do c = -c // reflect
				rot := sym & 3
				for step: i32 = 0; step < rot; step += 1 {
					nr := c
					nc := -r
					r = nr
					c = nc
				}
				pts[k][0] = r
				pts[k][1] = c
				if r < min_r do min_r = r
				if c < min_c do min_c = c
			}
			// Normalize to origin & insertion-sort points for deduplication
			for k: i32 = 0; k < 5; k += 1 {
				pts[k][0] -= min_r
				pts[k][1] -= min_c
			}
			for i: i32 = 1; i < 5; i += 1 {
				cur := pts[i]
				j := i - 1
				for j >= 0 && (pts[j][0] > cur[0] || (pts[j][0] == cur[0] && pts[j][1] > cur[1])) {
					pts[j + 1] = pts[j]
					j -= 1
				}
				pts[j + 1] = cur
			}
			dup := false
			for u: i32 = 0; u < uniq_cnt; u += 1 {
				same := true
				for k: i32 = 0; k < 5; k += 1 {
					if uniq[u][k][0] != pts[k][0] || uniq[u][k][1] != pts[k][1] {
						same = false
						break
					}
				}
				if same {
					dup = true
					break
				}
			}
			if !dup {
				uniq[uniq_cnt] = pts
				uniq_cnt += 1
			}
		}

		// Emit valid board placements
		cols: [6]i32
		for u: i32 = 0; u < uniq_cnt; u += 1 {
			max_r: i32 = 0
			max_c: i32 = 0
			for k: i32 = 0; k < 5; k += 1 {
				if uniq[u][k][0] > max_r do max_r = uniq[u][k][0]
				if uniq[u][k][1] > max_c do max_c = uniq[u][k][1]
			}
			r_lim := 6 - max_r
			c_lim := 10 - max_c
			// Symmetry breaking: restrict X pentomino (p==9) to top-left quadrant
			if p == 9 {
				if r_lim > 2 do r_lim = 2
				if c_lim > 4 do c_lim = 4
			}
			for r0: i32 = 0; r0 < r_lim; r0 += 1 {
				for c0: i32 = 0; c0 < c_lim; c0 += 1 {
					cols[0] = 1 + p
					for k: i32 = 0; k < 5; k += 1 {
						rr := r0 + uniq[u][k][0]
						cc := c0 + uniq[u][k][1]
						cols[1 + k] = 1 + 12 + rr * 10 + cc
					}
					dlx_add_row(dx, rid, cols[:])
					rid += 1
				}
			}
		}
	}

	dlx_search(dx, 0)
	if dx.solutions < 16 || dx.first_sol_len != 12 do return 0, false
	return fnv1a_u64(dx.sol_hash, u64(dx.nodes_visited)), true
}

run_dlx_suite :: proc "contextless" (h_in: u64) -> (u64, bool) {
	h := h_in
	dx := &g_dlx

	// 1. Two notoriously hard 9x9 Sudokus (AI Escargot + Arto Inkala 2012)
	escargot := [81]u8{
		1,0,0, 0,0,7, 0,9,0,
		0,3,0, 0,2,0, 0,0,8,
		0,0,9, 6,0,0, 5,0,0,
		0,0,5, 3,0,0, 9,0,0,
		0,1,0, 0,8,0, 0,0,2,
		6,0,0, 0,0,4, 0,0,0,
		3,0,0, 0,0,0, 0,1,0,
		0,4,0, 0,0,0, 0,0,7,
		0,0,7, 0,0,0, 3,0,0,
	}
	inkala := [81]u8{
		8,0,0, 0,0,0, 0,0,0,
		0,0,3, 6,0,0, 0,0,0,
		0,7,0, 0,9,0, 2,0,0,
		0,5,0, 0,0,7, 0,0,0,
		0,0,0, 0,4,5, 7,0,0,
		0,0,0, 1,0,0, 0,3,0,
		0,0,1, 0,0,0, 0,6,8,
		0,0,8, 5,0,0, 0,1,0,
		0,9,0, 0,0,0, 4,0,0,
	}

	s1, ok1 := solve_sudoku_dlx(dx, escargot)
	if !ok1 do return 0xDEAD5001, false
	h = fnv1a_u64(h, s1)

	s2, ok2 := solve_sudoku_dlx(dx, inkala)
	if !ok2 do return 0xDEAD5002, false
	h = fnv1a_u64(h, s2)

	// 2. 10-Queens Exact Cover with Primary (rows, cols) + Secondary (diagonals) Columns
	// Exact known solution count for N=10 is 724!
	{
		N :: 10
		dlx_init(dx, 2 * N, 4 * N - 2)
		dx.sol_limit = 2000
		cols: [4]i32
		for r: i32 = 0; r < N; r += 1 {
			for c: i32 = 0; c < N; c += 1 {
				cols[0] = 1 + r
				cols[1] = 1 + N + c
				cols[2] = 1 + 2 * N + (r + c)
				cols[3] = 1 + 2 * N + (2 * N - 1) + (r - c + N - 1)
				dlx_add_row(dx, r * N + c, cols[:])
			}
		}
		dlx_search(dx, 0)
		if dx.solutions != 724 do return 0xDEAD5003, false
		h = fnv1a_u64(h, dx.sol_hash)
		h = fnv1a_u64(h, u64(dx.solutions) << 32 | u64(dx.nodes_visited))
	}

	// 3. 6x10 Pentomino Exact Tiling (12 pieces, 60 cells, first 16 solutions)
	p_hash, ok3 := solve_pentomino_6x10_dlx(dx)
	if !ok3 do return 0xDEAD5004, false
	h = fnv1a_u64(h, p_hash)

	return h, true
}
