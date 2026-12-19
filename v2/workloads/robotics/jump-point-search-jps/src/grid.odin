package main

import "core:simd"

GRID_W :: 256
GRID_H :: 256
WORDS_PER_ROW :: GRID_W / 64 // 4 x u64 per row
NUM_CELLS :: GRID_W * GRID_H

I32x4 :: #simd[4]i32
U64x2 :: #simd[2]u64

OccupancyGrid :: struct {
	// 1 = blocked, 0 = walkable
	rows: [GRID_H][WORDS_PER_ROW]u64,
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

grid_clear :: proc "contextless" (g: ^OccupancyGrid) {
	zero := U64x2{0, 0}
	for y in 0 ..< GRID_H {
		// SIMD128 store for 4 u64 words per row
		p0 := cast(^U64x2)&g.rows[y][0]
		p1 := cast(^U64x2)&g.rows[y][2]
		p0^ = zero
		p1^ = zero
	}
}

grid_set_blocked :: proc "contextless" (g: ^OccupancyGrid, x, y: i32) {
	if x < 0 || x >= GRID_W || y < 0 || y >= GRID_H {
		return
	}
	w := x >> 6
	b := u64(x & 63)
	g.rows[y][w] |= (u64(1) << b)
}

grid_clear_blocked :: proc "contextless" (g: ^OccupancyGrid, x, y: i32) {
	if x < 0 || x >= GRID_W || y < 0 || y >= GRID_H {
		return
	}
	w := x >> 6
	b := u64(x & 63)
	g.rows[y][w] &= ~(u64(1) << b)
}

grid_is_blocked :: proc "contextless" (g: ^OccupancyGrid, x, y: i32) -> bool {
	if x < 0 || x >= GRID_W || y < 0 || y >= GRID_H {
		return true
	}
	w := x >> 6
	b := u64(x & 63)
	return ((g.rows[y][w] >> b) & 1) != 0
}

grid_is_walkable :: proc "contextless" (g: ^OccupancyGrid, x, y: i32) -> bool {
	return !grid_is_blocked(g, x, y)
}

// Checks 4 horizontal cells [x0..x0+3] at row y using SIMD128 for fast path validation
grid_count_blocked_4 :: proc "contextless" (g: ^OccupancyGrid, x0, y: i32) -> i32 {
	if y < 0 || y >= GRID_H {
		return 4
	}
	xs := I32x4{x0, x0 + 1, x0 + 2, x0 + 3}
	arr := simd.to_array(xs)
	cnt: i32 = 0
	for k in 0 ..< 4 {
		if grid_is_blocked(g, arr[k], y) {
			cnt += 1
		}
	}
	return cnt
}

fill_rect :: proc "contextless" (g: ^OccupancyGrid, x0, y0, x1, y1: i32, blocked: bool) {
	for y in y0 ..< y1 {
		for x in x0 ..< x1 {
			if blocked {
				grid_set_blocked(g, x, y)
			} else {
				grid_clear_blocked(g, x, y)
			}
		}
	}
}

// Generates a realistic 256x256 warehouse/office floorplan with rooms, doorways, shelves, and pillars.
build_warehouse_map :: proc "contextless" (g: ^OccupancyGrid, seed: u64) {
	grid_clear(g)
	rng := seed

	// Outer border walls
	fill_rect(g, 0, 0, GRID_W, 2, true)
	fill_rect(g, 0, GRID_H - 2, GRID_W, GRID_H, true)
	fill_rect(g, 0, 0, 2, GRID_H, true)
	fill_rect(g, GRID_W - 2, 0, GRID_W, GRID_H, true)

	// Macro vertical & horizontal partition walls with staggered doorways
	for bx := 48; bx < GRID_W - 16; bx += 52 {
		fill_rect(g, i32(bx), 2, i32(bx + 2), GRID_H - 2, true)
		// Carve 3 doorways along each partition wall
		for d in 0 ..< 3 {
			dy := i32(24 + d * 78) + i32(splitmix64(&rng) % 24)
			fill_rect(g, i32(bx), dy, i32(bx + 2), dy + 9, false)
		}
	}

	for by := 56; by < GRID_H - 16; by += 64 {
		fill_rect(g, 2, i32(by), GRID_W - 2, i32(by + 2), true)
		for d in 0 ..< 4 {
			dx := i32(18 + d * 56) + i32(splitmix64(&rng) % 18)
			fill_rect(g, dx, i32(by), dx + 9, i32(by + 2), false)
		}
	}

	// Warehouse racking aisles inside rooms
	for ry := 14; ry < GRID_H - 20; ry += 22 {
		if (ry % 64) < 6 {
			continue
		}
		for rx := 12; rx < GRID_W - 24; rx += 26 {
			if (rx % 52) < 6 {
				continue
			}
			if (splitmix64(&rng) & 3) != 0 {
				w := 8 + i32(splitmix64(&rng) % 7)
				fill_rect(g, i32(rx), i32(ry), i32(rx) + w, i32(ry) + 3, true)
			}
		}
	}

	// Scattered 3x3 structural columns & pallets
	for _ in 0 ..< 90 {
		px := 8 + i32(splitmix64(&rng) % (GRID_W - 16))
		py := 8 + i32(splitmix64(&rng) % (GRID_H - 16))
		fill_rect(g, px, py, px + 3, py + 3, true)
	}
}
