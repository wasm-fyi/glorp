package main

g_grid: OccupancyGrid
g_ws: JpsWorkspace

fnv1a64 :: proc "contextless" (h, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

find_nearest_open :: proc "contextless" (g: ^OccupancyGrid, x0, y0: i32) -> (i32, i32) {
	for r in 0 ..< 16 {
		for dy in -r ..= r {
			for dx in -r ..= r {
				nx := x0 + i32(dx)
				ny := y0 + i32(dy)
				if nx >= 2 && nx < GRID_W - 2 && ny >= 2 && ny < GRID_H - 2 {
					if grid_is_walkable(g, nx, ny) {
						return nx, ny
					}
				}
			}
		}
	}
	return x0, y0
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	hash: u64 = 14695981039346656037

	for mapIdx in 0 ..< 2 {
		build_warehouse_map(&g_grid, 0xA1B2C3D4E5F60718 + u64(mapIdx) * 997)

		// 8 cross-warehouse long-range planning queries per map (16 total)
		queries := [8][4]i32{
			{8, 8, 244, 244},
			{244, 10, 12, 240},
			{16, 120, 238, 134},
			{130, 12, 122, 242},
			{24, 38, 212, 198},
			{220, 44, 34, 196},
			{64, 210, 198, 28},
			{192, 212, 58, 32},
		}

		for q in 0 ..< 8 {
			sx, sy := find_nearest_open(&g_grid, queries[q][0], queries[q][1])
			gx, gy := find_nearest_open(&g_grid, queries[q][2], queries[q][3])

			res := jps_plan(&g_grid, &g_ws, sx, sy, gx, gy)
			if !res.found || res.cost <= 0 {
				return 0xDEAD0001 ~ u64(mapIdx * 16 + q)
			}

			hash = fnv1a64(hash, u64(res.cost))
			hash = fnv1a64(hash, u64(res.jumpNodes))
			hash = fnv1a64(hash, u64(res.expanded))
			hash = fnv1a64(hash, u64(res.pathSteps))
			hash = fnv1a64(hash, res.checksum)
		}
	}

	return hash
}
