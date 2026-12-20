package main

import "base:intrinsics"

COST_ORTHO :: 1000
COST_DIAG :: 1414

JpsWorkspace :: struct {
	gCost:  [NUM_CELLS]i32,
	parent: [NUM_CELLS]i32,
	closed: [NUM_CELLS]u8,
	heap:   MinHeap,
}

JpsResult :: struct {
	found:     bool,
	cost:      i32,
	jumpNodes: i32,
	expanded:  i32,
	pathSteps: i32,
	checksum:  u64,
}

octile_heuristic :: #force_inline proc "contextless" (x0, y0, x1, y1: i32) -> i32 {
	dx := x1 - x0
	if dx < 0 do dx = -dx
	dy := y1 - y0
	if dy < 0 do dy = -dy
	mn := dx < dy ? dx : dy
	mx := dx > dy ? dx : dy
	return COST_DIAG * mn + COST_ORTHO * (mx - mn)
}

// Bitpacked horizontal jump scan using u64 occupancy words + ctz/clz when far from goal row
jump_horizontal :: proc "contextless" (
	g: ^OccupancyGrid,
	sx, sy, dx, gx, gy: i32,
) -> (i32, i32, bool) {
	x := sx
	y := sy

	for {
		x += dx
		if grid_is_blocked(g, x, y) {
			return 0, 0, false
		}
		if x == gx && y == gy {
			return x, y, true
		}
		// Forced neighbors under no-corner-cutting: obstacle at (x-dx, y+/-1) with open (x, y+/-1)
		if (grid_is_blocked(g, x - dx, y - 1) && grid_is_walkable(g, x, y - 1)) ||
		   (grid_is_blocked(g, x - dx, y + 1) && grid_is_walkable(g, x, y + 1)) {
			return x, y, true
		}

		// Fast word-skip when aligned and strictly inside open 64-bit chunk with no obstacles
		// in rows y-1, y, y+1 across the entire u64 word and goal not in this word
		if dx > 0 && (x & 63) == 0 && x + 63 < GRID_W && y != gy {
			w := x >> 6
			comb := g.rows[y][w] | g.rows[y - 1][w] | g.rows[y + 1][w]
			if comb == 0 {
				x += 63
				continue
			}
		} else if dx < 0 && (x & 63) == 63 && x - 63 >= 0 && y != gy {
			w := x >> 6
			comb := g.rows[y][w] | g.rows[y - 1][w] | g.rows[y + 1][w]
			if comb == 0 {
				x -= 63
				continue
			}
		}
	}
}

// Vertical jump scan along column x
jump_vertical :: proc "contextless" (
	g: ^OccupancyGrid,
	sx, sy, dy, gx, gy: i32,
) -> (i32, i32, bool) {
	x := sx
	y := sy

	for {
		y += dy
		if grid_is_blocked(g, x, y) {
			return 0, 0, false
		}
		if x == gx && y == gy {
			return x, y, true
		}
		if (grid_is_blocked(g, x - 1, y - dy) && grid_is_walkable(g, x - 1, y)) ||
		   (grid_is_blocked(g, x + 1, y - dy) && grid_is_walkable(g, x + 1, y)) {
			return x, y, true
		}
	}
}

// Iterative Harabor-Grastien Jump Point Search jump along direction (dx, dy)
jps_jump :: proc "contextless" (
	g: ^OccupancyGrid,
	sx, sy, dx, dy, gx, gy: i32,
) -> (i32, i32, bool) {
	if dy == 0 {
		return jump_horizontal(g, sx, sy, dx, gx, gy)
	}
	if dx == 0 {
		return jump_vertical(g, sx, sy, dy, gx, gy)
	}

	x := sx
	y := sy
	for {
		// Prevent diagonal corner cutting
		if grid_is_blocked(g, x + dx, y) || grid_is_blocked(g, x, y + dy) {
			return 0, 0, false
		}
		x += dx
		y += dy
		if grid_is_blocked(g, x, y) {
			return 0, 0, false
		}
		if x == gx && y == gy {
			return x, y, true
		}
		// Orthogonal sub-jumps
		if _, _, okH := jump_horizontal(g, x, y, dx, gx, gy); okH {
			return x, y, true
		}
		if _, _, okV := jump_vertical(g, x, y, dy, gx, gy); okV {
			return x, y, true
		}
	}
}

jps_prune_directions :: proc "contextless" (
	g: ^OccupancyGrid,
	x, y, px, py: i32,
	dirsX, dirsY: ^[8]i32,
) -> i32 {
	if px < 0 {
		// Start node: all 8 directions (diagonal allowed only if both ortho neighbors open)
		n: i32 = 0
		ortho := [4][2]i32{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}
		for i in 0 ..< 4 {
			dx, dy := ortho[i][0], ortho[i][1]
			if grid_is_walkable(g, x + dx, y + dy) {
				dirsX[n] = dx
				dirsY[n] = dy
				n += 1
			}
		}
		diag := [4][2]i32{{1, 1}, {1, -1}, {-1, 1}, {-1, -1}}
		for i in 0 ..< 4 {
			dx, dy := diag[i][0], diag[i][1]
			if grid_is_walkable(g, x + dx, y) && grid_is_walkable(g, x, y + dy) && grid_is_walkable(g, x + dx, y + dy) {
				dirsX[n] = dx
				dirsY[n] = dy
				n += 1
			}
		}
		return n
	}

	dx := x - px
	if dx > 0 do dx = 1
	else if dx < 0 do dx = -1
	dy := y - py
	if dy > 0 do dy = 1
	else if dy < 0 do dy = -1

	n: i32 = 0
	if dx != 0 && dy != 0 {
		// Diagonal arrival (no-corner-cutting): 3 natural directions
		openX := grid_is_walkable(g, x + dx, y)
		openY := grid_is_walkable(g, x, y + dy)
		if openX {
			dirsX[n] = dx; dirsY[n] = 0; n += 1
		}
		if openY {
			dirsX[n] = 0; dirsY[n] = dy; n += 1
		}
		if openX && openY && grid_is_walkable(g, x + dx, y + dy) {
			dirsX[n] = dx; dirsY[n] = dy; n += 1
		}
	} else if dx != 0 {
		// Horizontal arrival (no-corner-cutting): natural + orthogonal/diagonal forced turns
		openFwd := grid_is_walkable(g, x + dx, y)
		if openFwd {
			dirsX[n] = dx; dirsY[n] = 0; n += 1
		}
		if grid_is_blocked(g, x - dx, y - 1) && grid_is_walkable(g, x, y - 1) {
			dirsX[n] = 0; dirsY[n] = -1; n += 1
			if openFwd && grid_is_walkable(g, x + dx, y - 1) {
				dirsX[n] = dx; dirsY[n] = -1; n += 1
			}
		}
		if grid_is_blocked(g, x - dx, y + 1) && grid_is_walkable(g, x, y + 1) {
			dirsX[n] = 0; dirsY[n] = 1; n += 1
			if openFwd && grid_is_walkable(g, x + dx, y + 1) {
				dirsX[n] = dx; dirsY[n] = 1; n += 1
			}
		}
	} else {
		// Vertical arrival (no-corner-cutting): natural + orthogonal/diagonal forced turns
		openFwd := grid_is_walkable(g, x, y + dy)
		if openFwd {
			dirsX[n] = 0; dirsY[n] = dy; n += 1
		}
		if grid_is_blocked(g, x - 1, y - dy) && grid_is_walkable(g, x - 1, y) {
			dirsX[n] = -1; dirsY[n] = 0; n += 1
			if openFwd && grid_is_walkable(g, x - 1, y + dy) {
				dirsX[n] = -1; dirsY[n] = dy; n += 1
			}
		}
		if grid_is_blocked(g, x + 1, y - dy) && grid_is_walkable(g, x + 1, y) {
			dirsX[n] = 1; dirsY[n] = 0; n += 1
			if openFwd && grid_is_walkable(g, x + 1, y + dy) {
				dirsX[n] = 1; dirsY[n] = dy; n += 1
			}
		}
	}
	return n
}

jps_plan :: proc "contextless" (
	g: ^OccupancyGrid,
	ws: ^JpsWorkspace,
	sx, sy, gx, gy: i32,
) -> JpsResult {
	res := JpsResult{}
	if grid_is_blocked(g, sx, sy) || grid_is_blocked(g, gx, gy) {
		return res
	}

	// SIMD128 bulk initialization of gCost, parent, closed
	inf4 := I32x4{0x3fffffff, 0x3fffffff, 0x3fffffff, 0x3fffffff}
	neg4 := I32x4{-1, -1, -1, -1}
	for i := 0; i < NUM_CELLS; i += 4 {
		(cast(^I32x4)&ws.gCost[i])^ = inf4
		(cast(^I32x4)&ws.parent[i])^ = neg4
	}
	intrinsics.mem_zero(&ws.closed[0], NUM_CELLS)
	heap_reset(&ws.heap)

	startIdx := sy * GRID_W + sx
	goalIdx := gy * GRID_W + gx
	ws.gCost[startIdx] = 0
	h0 := octile_heuristic(sx, sy, gx, gy)
	heap_push(&ws.heap, HeapEntry{idx = startIdx, fCost = h0, gCost = 0})

	dirsX: [8]i32
	dirsY: [8]i32

	for ws.heap.size > 0 {
		cur := heap_pop(&ws.heap)
		if ws.closed[cur.idx] != 0 {
			continue
		}
		ws.closed[cur.idx] = 1
		res.expanded += 1

		if cur.idx == goalIdx {
			res.found = true
			res.cost = cur.gCost
			break
		}

		cx := cur.idx % GRID_W
		cy := cur.idx / GRID_W
		pIdx := ws.parent[cur.idx]
		px: i32 = -1
		py: i32 = -1
		if pIdx >= 0 {
			px = pIdx % GRID_W
			py = pIdx / GRID_W
		}

		nd := jps_prune_directions(g, cx, cy, px, py, &dirsX, &dirsY)
		for d in 0 ..< nd {
			jx, jy, ok := jps_jump(g, cx, cy, dirsX[d], dirsY[d], gx, gy)
			if !ok {
				continue
			}
			jIdx := jy * GRID_W + jx
			if ws.closed[jIdx] != 0 {
				continue
			}
			stepCost := octile_heuristic(cx, cy, jx, jy)
			newG := cur.gCost + stepCost
			if newG < ws.gCost[jIdx] {
				ws.gCost[jIdx] = newG
				ws.parent[jIdx] = cur.idx
				f := newG + octile_heuristic(jx, jy, gx, gy)
				heap_push(&ws.heap, HeapEntry{idx = jIdx, fCost = f, gCost = newG})
			}
		}
	}

	if !res.found {
		return res
	}

	// Reconstruct jump-point chain and verify every step along each jump segment is collision-free
	hash: u64 = 14695981039346656037
	curIdx := goalIdx
	for curIdx >= 0 {
		res.jumpNodes += 1
		cx := curIdx % GRID_W
		cy := curIdx / GRID_W
		hash = (hash ~ u64(cx * 313 + cy)) * 1099511628211

		pIdx := ws.parent[curIdx]
		if pIdx < 0 {
			break
		}
		px := pIdx % GRID_W
		py := pIdx / GRID_W

		sxStep := cx - px
		if sxStep > 0 do sxStep = 1
		else if sxStep < 0 do sxStep = -1
		syStep := cy - py
		if syStep > 0 do syStep = 1
		else if syStep < 0 do syStep = -1

		tx, ty := px, py
		for tx != cx || ty != cy {
			if sxStep != 0 && syStep != 0 {
				if grid_is_blocked(g, tx + sxStep, ty) || grid_is_blocked(g, tx, ty + syStep) {
					res.found = false
					return res
				}
			}
			tx += sxStep
			ty += syStep
			if grid_is_blocked(g, tx, ty) {
				res.found = false
				return res
			}
			res.pathSteps += 1
		}

		curIdx = pIdx
	}

	res.checksum = hash
	return res
}
