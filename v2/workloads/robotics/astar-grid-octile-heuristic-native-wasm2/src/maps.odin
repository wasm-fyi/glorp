package main

// Map 0: Warehouse aisles with pallet racks and narrow cross-aisle doorways
build_warehouse_map :: proc "contextless" (g: ^GridMap) {
	grid_clear(g)

	// Outer perimeter walls
	grid_set_rect(g, 0, 0, GRID_W - 1, 2, OBSTACLE_COST)
	grid_set_rect(g, 0, GRID_H - 3, GRID_W - 1, GRID_H - 1, OBSTACLE_COST)
	grid_set_rect(g, 0, 0, 2, GRID_H - 1, OBSTACLE_COST)
	grid_set_rect(g, GRID_W - 3, 0, GRID_W - 1, GRID_H - 1, OBSTACLE_COST)

	// Pallet rack rows with staggered cross-aisle gaps
	for row := i32(18); row < GRID_H - 20; row += 22 {
		gap1 := 32 + ((row * 3) % 44)
		gap2 := 112 + ((row * 5) % 44)
		grid_set_rect(g, 14, row, gap1 - 5, row + 6, OBSTACLE_COST)
		grid_set_rect(g, gap1 + 6, row, gap2 - 5, row + 6, OBSTACLE_COST)
		grid_set_rect(g, gap2 + 6, row, GRID_W - 15, row + 6, OBSTACLE_COST)
	}

	// High-traffic / wet floor cost zones inside main aisles
	grid_set_rect(g, 42, 42, 82, 58, 35)
	grid_set_rect(g, 110, 108, 154, 130, 45)

	grid_inflate_clearance(g, 2)
}

// Map 1: U-shaped bug-trap canyons and concentric baffles
build_bugtrap_map :: proc "contextless" (g: ^GridMap) {
	grid_clear(g)

	// Outer perimeter
	grid_set_rect(g, 0, 0, GRID_W - 1, 1, OBSTACLE_COST)
	grid_set_rect(g, 0, GRID_H - 2, GRID_W - 1, GRID_H - 1, OBSTACLE_COST)
	grid_set_rect(g, 0, 0, 1, GRID_H - 1, OBSTACLE_COST)
	grid_set_rect(g, GRID_W - 2, 0, GRID_W - 1, GRID_H - 1, OBSTACLE_COST)

	// Large U-shaped concave trap facing left
	grid_set_rect(g, 56, 40, 132, 44, OBSTACLE_COST)
	grid_set_rect(g, 56, 148, 132, 152, OBSTACLE_COST)
	grid_set_rect(g, 128, 40, 132, 152, OBSTACLE_COST)

	// Inner nested trap
	grid_set_rect(g, 74, 68, 112, 71, OBSTACLE_COST)
	grid_set_rect(g, 74, 120, 112, 123, OBSTACLE_COST)
	grid_set_rect(g, 74, 68, 77, 123, OBSTACLE_COST)

	// Scattered pillars outside
	for y := i32(20); y < GRID_H - 20; y += 34 {
		for x := i32(20); x < 48; x += 18 {
			grid_set_rect(g, x, y, x + 4, y + 4, OBSTACLE_COST)
		}
	}

	grid_inflate_clearance(g, 2)
}

// Map 2: Cluttered factory floor with procedural pillars and sloped hazard zones
build_cluttered_map :: proc "contextless" (g: ^GridMap) {
	grid_clear(g)

	rng: u64 = 0x77129c8a510f44d1
	for i in 0 ..< 85 {
		rng = rng * 6364136223846793005 + 1442695040888963407
		px := i32(10 + ((rng >> 16) % u64(GRID_W - 26)))
		rng = rng * 6364136223846793005 + 1442695040888963407
		py := i32(10 + ((rng >> 16) % u64(GRID_H - 26)))
		w := i32(4 + ((rng >> 8) & 7))
		h := i32(4 + ((rng >> 12) & 7))
		if (i & 3) == 0 {
			grid_set_rect(g, px, py, px + w + 4, py + h + 4, 40)
		} else {
			grid_set_rect(g, px, py, px + w, py + h, OBSTACLE_COST)
		}
	}

	// Ensure key test corridors near corners remain clear
	grid_set_rect(g, 4, 4, 16, 16, BASE_CELL_COST)
	grid_set_rect(g, GRID_W - 17, GRID_H - 17, GRID_W - 5, GRID_H - 5, BASE_CELL_COST)
	grid_set_rect(g, GRID_W - 17, 4, GRID_W - 5, 16, BASE_CELL_COST)
	grid_set_rect(g, 4, GRID_H - 17, 16, GRID_H - 5, BASE_CELL_COST)

	grid_inflate_clearance(g, 2)
}
