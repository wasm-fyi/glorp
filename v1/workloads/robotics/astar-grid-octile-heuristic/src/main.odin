package main

g_grid: GridMap
g_ws: AStarWorkspace

fnv1a64_u64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xFF
		h *= 0x100000001b3
	}
	return h
}

verify_golden :: proc "contextless" (h: ^u64) -> u32 {
	astar_init(&g_ws)

	// 1. Open grid exact octile distance: (10,10) -> (40,30) has dx=30, dy=20 -> 10*1000 + 20*1414 = 38280
	grid_clear(&g_grid)
	r1 := plan_astar(&g_grid, &g_ws, 10, 10, 40, 30, 1, 1, false)
	if !r1.found || r1.total_cost != 38280 {
		return 1
	}
	h^ = fnv1a64_u64(h^, u64(r1.total_cost))

	// 2. Sealed room -> unreachable (found == false)
	grid_set_rect(&g_grid, 70, 70, 90, 70, OBSTACLE_COST)
	grid_set_rect(&g_grid, 70, 90, 90, 90, OBSTACLE_COST)
	grid_set_rect(&g_grid, 70, 70, 70, 90, OBSTACLE_COST)
	grid_set_rect(&g_grid, 90, 70, 90, 90, OBSTACLE_COST)
	grid_inflate_clearance(&g_grid, 0)
	r2 := plan_astar(&g_grid, &g_ws, 10, 10, 80, 80, 1, 1, false)
	if r2.found {
		return 2
	}

	// 3. Bug-trap map: optimal w=1.0 vs weighted w=1.5 satisfies optimal_cost <= weighted_cost
	build_bugtrap_map(&g_grid)
	r_opt := plan_astar(&g_grid, &g_ws, 96, 96, 168, 96, 1, 1, true)
	r_wgt := plan_astar(&g_grid, &g_ws, 96, 96, 168, 96, 3, 2, true)
	if !r_opt.found || !r_wgt.found || r_opt.total_cost > r_wgt.total_cost {
		return 3
	}
	h^ = fnv1a64_u64(h^, r_opt.path_hash)
	h^ = fnv1a64_u64(h^, r_wgt.path_hash)

	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037
	err := verify_golden(&h)
	if err != 0 {
		return 0xDEAD0000 | u64(err)
	}

	Query :: struct {
		sx, sy, gx, gy: i32,
		wn, wd:         u32,
	}

	// Map 0: Warehouse missions (optimal + weighted A*)
	build_warehouse_map(&g_grid)
	wh_queries := [4]Query{
		{8, 8, 180, 180, 1, 1},
		{180, 8, 8, 180, 5, 4},
		{16, 96, 176, 96, 1, 1},
		{96, 10, 96, 182, 3, 2},
	}
	for q in wh_queries {
		r := plan_astar(&g_grid, &g_ws, q.sx, q.sy, q.gx, q.gy, q.wn, q.wd, true)
		if !r.found do return 0xDEAD0100
		h = fnv1a64_u64(h, u64(r.total_cost))
		h = fnv1a64_u64(h, u64(r.path_len))
		h = fnv1a64_u64(h, u64(r.expanded))
		h = fnv1a64_u64(h, r.path_hash)
	}

	// Map 1: Bug-trap canyon missions
	build_bugtrap_map(&g_grid)
	bt_queries := [4]Query{
		{92, 96, 172, 96, 1, 1},
		{92, 96, 172, 96, 5, 4},
		{16, 16, 110, 96, 1, 1},
		{16, 176, 172, 24, 3, 2},
	}
	for q in bt_queries {
		r := plan_astar(&g_grid, &g_ws, q.sx, q.sy, q.gx, q.gy, q.wn, q.wd, true)
		if !r.found do return 0xDEAD0200
		h = fnv1a64_u64(h, u64(r.total_cost))
		h = fnv1a64_u64(h, u64(r.path_len))
		h = fnv1a64_u64(h, u64(r.expanded))
		h = fnv1a64_u64(h, r.path_hash)
	}

	// Map 2: Cluttered factory floor missions
	build_cluttered_map(&g_grid)
	cl_queries := [4]Query{
		{8, 8, 182, 182, 1, 1},
		{182, 8, 8, 182, 5, 4},
		{8, 8, 182, 12, 1, 1},
		{10, 182, 182, 182, 3, 2},
	}
	for q in cl_queries {
		r := plan_astar(&g_grid, &g_ws, q.sx, q.sy, q.gx, q.gy, q.wn, q.wd, true)
		if !r.found do return 0xDEAD0300
		h = fnv1a64_u64(h, u64(r.total_cost))
		h = fnv1a64_u64(h, u64(r.path_len))
		h = fnv1a64_u64(h, u64(r.expanded))
		h = fnv1a64_u64(h, r.path_hash)
	}

	return h
}
