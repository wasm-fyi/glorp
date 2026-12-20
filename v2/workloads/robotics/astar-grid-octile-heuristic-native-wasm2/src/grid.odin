package main

GRID_W :: 192
GRID_H :: 192
GRID_N :: GRID_W * GRID_H

OBSTACLE_COST :: u8(255)
BASE_CELL_COST :: u8(10)

GridMap :: struct {
	raw_cost:  [GRID_N]u8, // 255 = obstacle, 10..200 = traversal penalty (10 = 1.0x)
	cost:      [GRID_N]u8, // inflated costmap after robot clearance layer
	dist_obs:  [GRID_N]u8, // chamfer distance to nearest obstacle (for clearance)
	bfs_queue: [GRID_N]i32,
}

grid_clear :: proc "contextless" (g: ^GridMap) {
	for i in 0 ..< GRID_N {
		g.raw_cost[i] = BASE_CELL_COST
		g.cost[i] = BASE_CELL_COST
		g.dist_obs[i] = 255
	}
}

grid_set_rect :: proc "contextless" (g: ^GridMap, x0, y0, x1, y1: i32, val: u8) {
	xa := x0 < 0 ? 0 : x0
	ya := y0 < 0 ? 0 : y0
	xb := x1 >= GRID_W ? GRID_W - 1 : x1
	yb := y1 >= GRID_H ? GRID_H - 1 : y1
	for y in ya ..= yb {
		row := y * GRID_W
		for x in xa ..= xb {
			g.raw_cost[row + x] = val
		}
	}
}

// Compute 2-cell obstacle inflation / costmap clearance layer via multi-source BFS
grid_inflate_clearance :: proc "contextless" (g: ^GridMap, inflation_radius: u8) {
	head: i32 = 0
	tail: i32 = 0

	for i in 0 ..< GRID_N {
		g.cost[i] = g.raw_cost[i]
		if g.raw_cost[i] == OBSTACLE_COST {
			g.dist_obs[i] = 0
			g.bfs_queue[tail] = i32(i)
			tail += 1
		} else {
			g.dist_obs[i] = 255
		}
	}

	dx4 := [4]i32{1, -1, 0, 0}
	dy4 := [4]i32{0, 0, 1, -1}

	for head < tail {
		cur := g.bfs_queue[head]
		head += 1
		d := g.dist_obs[cur]
		if d >= inflation_radius do continue

		cx := cur % GRID_W
		cy := cur / GRID_W
		nd := d + 1

		for k in 0 ..< 4 {
			nx := cx + dx4[k]
			ny := cy + dy4[k]
			if nx < 0 || nx >= GRID_W || ny < 0 || ny >= GRID_H do continue
			nidx := ny * GRID_W + nx
			if nd < g.dist_obs[nidx] {
				g.dist_obs[nidx] = nd
				if g.cost[nidx] != OBSTACLE_COST {
					// Add clearance penalty near walls without blocking narrow doorways
					extra := u16(inflation_radius - nd + 1) * 5
					sum := u16(g.cost[nidx]) + extra
					g.cost[nidx] = sum > 240 ? 240 : u8(sum)
				}
				g.bfs_queue[tail] = nidx
				tail += 1
			}
		}
	}
}
