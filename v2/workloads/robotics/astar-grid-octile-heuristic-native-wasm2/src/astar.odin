package main

// Fixed-point distance constants (1.0 -> 1000, sqrt(2) -> 1414)
D_CARDINAL :: u32(1000)
D_DIAGONAL :: u32(1414)

AStarWorkspace :: struct {
	g_score:    [GRID_N]u32,
	parent:     [GRID_N]i32,
	open_gen:   [GRID_N]u32,
	closed_gen: [GRID_N]u32,
	heap:       QuaternaryHeap,
	path:       [GRID_N]i32,
	gen:        u32,
}

PlanResult :: struct {
	found:      bool,
	total_cost: u32,
	path_len:   u32,
	expanded:   u32,
	path_hash:  u64,
}

astar_init :: proc "contextless" (ws: ^AStarWorkspace) {
	ws.gen = 1
	for i in 0 ..< GRID_N {
		ws.open_gen[i] = 0
		ws.closed_gen[i] = 0
		ws.heap.pos[i] = -1
	}
	ws.heap.size = 0
}

octile_heuristic :: proc "contextless" (x, y, gx, gy, sx, sy: i32, weight_num, weight_den: u32) -> (f_h: u32, tie: u32) {
	dx := u32(x >= gx ? x - gx : gx - x)
	dy := u32(y >= gy ? y - gy : gy - y)
	dmin := dx < dy ? dx : dy
	base := D_CARDINAL * (dx + dy) - (2 * D_CARDINAL - D_DIAGONAL) * dmin
	weighted := (base * weight_num) / weight_den

	// Cross-product tie-breaker for straight-line preference
	cross1 := (x - gx) * (sy - gy)
	cross2 := (sx - gx) * (y - gy)
	cross_abs := u32(cross1 >= cross2 ? cross1 - cross2 : cross2 - cross1)
	tie = base + (cross_abs >> 2)
	return weighted, tie
}

plan_astar :: proc "contextless" (
	g: ^GridMap,
	ws: ^AStarWorkspace,
	sx, sy, gx, gy: i32,
	weight_num, weight_den: u32,
	use_terrain_cost: bool,
) -> PlanResult {
	res := PlanResult{}
	if sx < 0 || sx >= GRID_W || sy < 0 || sy >= GRID_H do return res
	if gx < 0 || gx >= GRID_W || gy < 0 || gy >= GRID_H do return res

	start := sy * GRID_W + sx
	goal := gy * GRID_W + gx
	if g.cost[start] == OBSTACLE_COST || g.cost[goal] == OBSTACLE_COST do return res

	// Clear active heap positions before incrementing generation stamp
	for i in 0 ..< ws.heap.size {
		ws.heap.pos[ws.heap.nodes[i].cell] = -1
	}
	ws.heap.size = 0
	ws.gen += 1
	if ws.gen == 0 {
		astar_init(ws)
	}
	gen := ws.gen

	ws.g_score[start] = 0
	ws.parent[start] = -1
	ws.open_gen[start] = gen

	h0, tie0 := octile_heuristic(sx, sy, gx, gy, sx, sy, weight_num, weight_den)
	heap_push_or_decrease(&ws.heap, start, h0, tie0)

	// 8-connected neighbor offsets
	ndx := [8]i32{1, -1, 0, 0, 1, 1, -1, -1}
	ndy := [8]i32{0, 0, 1, -1, 1, -1, 1, -1}
	step_base := [8]u32{
		D_CARDINAL, D_CARDINAL, D_CARDINAL, D_CARDINAL,
		D_DIAGONAL, D_DIAGONAL, D_DIAGONAL, D_DIAGONAL,
	}

	for ws.heap.size > 0 {
		cur_node := heap_pop(&ws.heap)
		cur := cur_node.cell

		if cur == goal {
			res.found = true
			res.total_cost = ws.g_score[goal]

			// Reconstruct reverse path
			plen: u32 = 0
			trace := goal
			for trace >= 0 && plen < GRID_N {
				ws.path[plen] = trace
				plen += 1
				trace = ws.parent[trace]
			}
			res.path_len = plen

			// Verify path validity and compute path hash
			ph: u64 = 14695981039346656037
			for i: u32 = 0; i < plen; i += 1 {
				c := ws.path[plen - 1 - i]
				if g.cost[c] == OBSTACLE_COST {
					res.found = false
					return res
				}
				if i > 0 {
					prev := ws.path[plen - i]
					px := prev % GRID_W
					py := prev / GRID_W
					cx := c % GRID_W
					cy := c / GRID_W
					adx := cx >= px ? cx - px : px - cx
					ady := cy >= py ? cy - py : py - cy
					if adx > 1 || ady > 1 || (adx == 0 && ady == 0) {
						res.found = false
						return res
					}
					if adx == 1 && ady == 1 {
						if g.cost[py * GRID_W + cx] == OBSTACLE_COST || g.cost[cy * GRID_W + px] == OBSTACLE_COST {
							res.found = false
							return res
						}
					}
				}
				ph ~= u64(c)
				ph *= 0x100000001b3
			}
			res.path_hash = ph
			return res
		}

		ws.closed_gen[cur] = gen
		res.expanded += 1

		cx := cur % GRID_W
		cy := cur / GRID_W
		cur_g := ws.g_score[cur]
		cur_cost := use_terrain_cost ? u32(g.cost[cur]) : u32(BASE_CELL_COST)

		for k in 0 ..< 8 {
			nx := cx + ndx[k]
			ny := cy + ndy[k]
			if nx < 0 || nx >= GRID_W || ny < 0 || ny >= GRID_H do continue

			nidx := ny * GRID_W + nx
			if ws.closed_gen[nidx] == gen do continue
			ncost_raw := g.cost[nidx]
			if ncost_raw == OBSTACLE_COST do continue

			// Prevent diagonal corner-cutting across orthogonal obstacle corners
			if k >= 4 {
				c1 := g.cost[cy * GRID_W + nx]
				c2 := g.cost[ny * GRID_W + cx]
				if c1 == OBSTACLE_COST || c2 == OBSTACLE_COST do continue
			}

			step_cost := step_base[k]
			if use_terrain_cost {
				avg_mult := (cur_cost + u32(ncost_raw)) / 2
				step_cost = (step_cost * avg_mult) / u32(BASE_CELL_COST)
			}
			tentative_g := cur_g + step_cost

			if ws.open_gen[nidx] != gen || tentative_g < ws.g_score[nidx] {
				ws.open_gen[nidx] = gen
				ws.g_score[nidx] = tentative_g
				ws.parent[nidx] = cur
				h_val, tie := octile_heuristic(nx, ny, gx, gy, sx, sy, weight_num, weight_den)
				heap_push_or_decrease(&ws.heap, nidx, tentative_g + h_val, tie)
			}
		}
	}

	return res
}
