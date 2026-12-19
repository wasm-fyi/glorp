package main

MAP_W :: 128
MAP_H :: 128
MAP_CELLS :: MAP_W * MAP_H

CLUSTER_SZ :: 16
CLUSTERS_X :: MAP_W / CLUSTER_SZ // 8
CLUSTERS_Y :: MAP_H / CLUSTER_SZ // 8
NUM_CLUSTERS :: CLUSTERS_X * CLUSTERS_Y // 64

SUPER_SZ :: 32 // Level-2 super-clusters (4x4 = 16 super-clusters)

// Terrain movement cost per cell (0 = wall/impassable, 10 = floor, 15 = rough, 22 = mud).
GridMap :: struct {
	cost: [MAP_CELLS]u8,
}

g_map: GridMap
g_heap: MinHeap

// Flat A* / local A* scratch arrays (using epoch stamp to avoid O(N) clears on bounded searches!)
g_gscore: [MAP_CELLS]i32
g_parent: [MAP_CELLS]i32
g_stamp:  [MAP_CELLS]u32
g_epoch:  u32 = 1

next_epoch :: proc "contextless" () -> u32 {
	g_epoch += 1
	if g_epoch == 0 {
		for i in 0 ..< MAP_CELLS {
			g_stamp[i] = 0
		}
		g_epoch = 1
	}
	return g_epoch
}

iabs :: proc "contextless" (v: i32) -> i32 {
	return v < 0 ? -v : v
}

octile_h :: proc "contextless" (x0, y0, x1, y1: i32) -> i32 {
	dx := iabs(x1 - x0)
	dy := iabs(y1 - y0)
	mn := dx < dy ? dx : dy
	mx := dx > dy ? dx : dy
	return mn * 14 + (mx - mn) * 10
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

// Builds a structured 128x128 game map (rooms, corridors, mud patches, and choke walls).
build_scenario_map :: proc "contextless" (m: ^GridMap, mode: i32, seed: u64) {
	rng := seed
	for i in 0 ..< MAP_CELLS {
		m.cost[i] = 10
	}

	if mode == 0 {
		// Mode 0: Dungeon room grid with walls & doorways along and across cluster borders.
		for y in 0 ..< MAP_H {
			for x in 0 ..< MAP_W {
				if x == 0 || y == 0 || x == MAP_W - 1 || y == MAP_H - 1 {
					m.cost[y * MAP_W + x] = 0
					continue
				}
				// Interior room dividers every 16 cells with doors
				if (x % 16 == 0) || (y % 16 == 0) {
					m.cost[y * MAP_W + x] = 0
				}
			}
		}
		// Carve doors of width 2..7 across room walls
		for cy: i32 = 0; cy < CLUSTERS_Y; cy += 1 {
			for cx: i32 = 0; cx < CLUSTERS_X; cx += 1 {
				if cx + 1 < CLUSTERS_X {
					bx := (cx + 1) * CLUSTER_SZ
					door_y := cy * CLUSTER_SZ + 2 + i32(splitmix64(&rng) % 10)
					width := 2 + i32(splitmix64(&rng) % 5)
					for dy: i32 = 0; dy < width; dy += 1 {
						yy := door_y + dy
						if yy > 0 && yy < MAP_H - 1 {
							m.cost[yy * MAP_W + bx] = 10
						}
					}
				}
				if cy + 1 < CLUSTERS_Y {
					by := (cy + 1) * CLUSTER_SZ
					door_x := cx * CLUSTER_SZ + 2 + i32(splitmix64(&rng) % 10)
					width := 2 + i32(splitmix64(&rng) % 5)
					for dx: i32 = 0; dx < width; dx += 1 {
						xx := door_x + dx
						if xx > 0 && xx < MAP_W - 1 {
							m.cost[by * MAP_W + xx] = 10
						}
					}
				}
				// Add interior pillar obstacles and rough terrain inside rooms
				px := cx * CLUSTER_SZ + 5 + i32(splitmix64(&rng) % 6)
				py := cy * CLUSTER_SZ + 5 + i32(splitmix64(&rng) % 6)
				for oy: i32 = -1; oy <= 1; oy += 1 {
					for ox: i32 = -1; ox <= 1; ox += 1 {
						m.cost[(py + oy) * MAP_W + (px + ox)] = 0
					}
				}
				// Mud strip
				mx := cx * CLUSTER_SZ + 3
				my := cy * CLUSTER_SZ + 12
				for dx: i32 = 0; dx < 4; dx += 1 {
					if m.cost[my * MAP_W + mx + dx] != 0 {
						m.cost[my * MAP_W + mx + dx] = 18
					}
				}
			}
		}
	} else if mode == 1 {
		// Mode 1: City blocks with diagonal avenues and building footprints.
		for by: i32 = 0; by < 16; by += 1 {
			for bx: i32 = 0; bx < 16; bx += 1 {
				if (bx + by) % 3 == 0 && (bx != 7 || by != 7) {
					x0 := bx * 8 + 2
					y0 := by * 8 + 2
					for yy := y0; yy < y0 + 5; yy += 1 {
						for xx := x0; xx < x0 + 5; xx += 1 {
							if xx > 1 && xx < MAP_W - 2 && yy > 1 && yy < MAP_H - 2 {
								m.cost[yy * MAP_W + xx] = 0
							}
						}
					}
				} else if (splitmix64(&rng) & 3) == 0 {
					x0 := bx * 8 + 1
					y0 := by * 8 + 1
					for yy := y0; yy < y0 + 4; yy += 1 {
						for xx := x0; xx < x0 + 4; xx += 1 {
							if m.cost[yy * MAP_W + xx] != 0 {
								m.cost[yy * MAP_W + xx] = 15
							}
						}
					}
				}
			}
		}
	} else {
		// Mode 2: Winding cavern barriers with narrow passes and mud pools.
		for k: i32 = 0; k < 48; k += 1 {
			wx := 4 + i32(splitmix64(&rng) % (MAP_W - 8))
			wy := 4 + i32(splitmix64(&rng) % (MAP_H - 8))
			horiz := (splitmix64(&rng) & 1) == 0
			len := 10 + i32(splitmix64(&rng) % 18)
			for s: i32 = 0; s < len; s += 1 {
				xx := horiz ? wx + s : wx
				yy := horiz ? wy : wy + s
				if xx > 1 && xx < MAP_W - 2 && yy > 1 && yy < MAP_H - 2 {
					m.cost[yy * MAP_W + xx] = 0
				}
			}
		}
		for k: i32 = 0; k < 28; k += 1 {
			rx := 4 + i32(splitmix64(&rng) % (MAP_W - 10))
			ry := 4 + i32(splitmix64(&rng) % (MAP_H - 10))
			for yy := ry; yy < ry + 5; yy += 1 {
				for xx := rx; xx < rx + 5; xx += 1 {
					if m.cost[yy * MAP_W + xx] != 0 {
						m.cost[yy * MAP_W + xx] = 22
					}
				}
			}
		}
	}
}

DX8 := [8]i32{1, -1, 0, 0, 1, -1, 1, -1}
DY8 := [8]i32{0, 0, 1, -1, 1, 1, -1, -1}

// Bounded A* within [min_x..max_x) x [min_y..max_y). If out_path != nil, reconstructs cells.
bounded_astar :: proc "contextless" (
	m: ^GridMap,
	sx, sy, gx, gy: i32,
	min_x, min_y, max_x, max_y: i32,
	out_path: ^[4096]i32,
	out_len: ^i32,
) -> i32 {
	if sx < min_x || sx >= max_x || sy < min_y || sy >= max_y do return -1
	if gx < min_x || gx >= max_x || gy < min_y || gy >= max_y do return -1
	start := sy * MAP_W + sx
	goal := gy * MAP_W + gx
	if m.cost[start] == 0 || m.cost[goal] == 0 do return -1
	if start == goal {
		if out_path != nil && out_len != nil {
			out_path[0] = start
			out_len^ = 1
		}
		return 0
	}

	ep := next_epoch()
	heap_clear(&g_heap)
	g_stamp[start] = ep
	g_gscore[start] = 0
	g_parent[start] = -1
	heap_push(&g_heap, start, octile_h(sx, sy, gx, gy))

	for {
		item, ok := heap_pop(&g_heap)
		if !ok do break
		u := item.node
		if u == goal {
			if out_path != nil && out_len != nil {
				// Reconstruct in reverse then flip
				cnt: i32 = 0
				cur := goal
				for cur != -1 && cnt < 4096 {
					out_path[cnt] = cur
					cnt += 1
					cur = g_parent[cur]
				}
				for i in 0 ..< (cnt >> 1) {
					tmp := out_path[i]
					out_path[i] = out_path[cnt - 1 - i]
					out_path[cnt - 1 - i] = tmp
				}
				out_len^ = cnt
			}
			return g_gscore[goal]
		}

		ux := u % MAP_W
		uy := u / MAP_W
		ug := g_gscore[u]
		// Skip stale heap entries
		if item.f > ug + octile_h(ux, uy, gx, gy) do continue

		for d in 0 ..< 8 {
			nx := ux + DX8[d]
			ny := uy + DY8[d]
			if nx < min_x || nx >= max_x || ny < min_y || ny >= max_y do continue
			v := ny * MAP_W + nx
			c := i32(m.cost[v])
			if c == 0 do continue

			// Prevent diagonal corner cutting across walls
			if d >= 4 {
				if m.cost[uy * MAP_W + nx] == 0 || m.cost[ny * MAP_W + ux] == 0 do continue
			}

			step_cost := d < 4 ? c : (c * 14) / 10
			ng := ug + step_cost
			if g_stamp[v] != ep || ng < g_gscore[v] {
				g_stamp[v] = ep
				g_gscore[v] = ng
				g_parent[v] = u
				heap_push(&g_heap, v, ng + octile_h(nx, ny, gx, gy))
			}
		}
	}

	return -1
}
