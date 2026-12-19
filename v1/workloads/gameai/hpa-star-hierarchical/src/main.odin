package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

find_walkable_near :: proc "contextless" (m: ^GridMap, tx, ty: i32) -> (i32, i32) {
	for r: i32 = 0; r < 12; r += 1 {
		for dy := -r; dy <= r; dy += 1 {
			for dx := -r; dx <= r; dx += 1 {
				x := tx + dx
				y := ty + dy
				if x >= 1 && x < MAP_W - 1 && y >= 1 && y < MAP_H - 1 {
					if m.cost[y * MAP_W + x] != 0 {
						return x, y
					}
				}
			}
		}
	}
	return -1, -1
}

verify_kats :: proc "contextless" () -> (u64, bool) {
	h: u64 = 14695981039346656037
	build_scenario_map(&g_map, 0, 0x1122334455667788)
	build_hpa_hierarchy(&g_map, &g_graph)

	if g_graph.base_portals < 40 || g_graph.base_edges < 80 {
		return 0, false
	}

	// Compare HPA* against exact flat A* on cross-map queries
	sx, sy := find_walkable_near(&g_map, 4, 4)
	gx, gy := find_walkable_near(&g_map, 120, 120)
	if sx < 0 || gx < 0 do return 0, false

	flat_cost := bounded_astar(&g_map, sx, sy, gx, gy, 0, 0, MAP_W, MAP_H, nil, nil)
	hpa_cost, hpa_len, abs_steps := hpa_query(&g_map, &g_graph, sx, sy, gx, gy)
	if flat_cost <= 0 || hpa_cost < flat_cost || hpa_len < 10 || abs_steps < 4 {
		return 0, false
	}
	// HPA* suboptimality bound check: should stay well within 1.35x of optimal flat A*
	if hpa_cost * 100 > flat_cost * 135 {
		return 0, false
	}

	h = fnv1a64_u64(h, u64(g_graph.base_portals))
	h = fnv1a64_u64(h, u64(g_graph.base_edges))
	h = fnv1a64_u64(h, u64(flat_cost))
	h = fnv1a64_u64(h, u64(hpa_cost))
	h = fnv1a64_u64(h, u64(hpa_len))
	return h, true
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum, ok := verify_kats()
	if !ok do return 0xDEAD0001

	seeds := [3]u64{
		0x9e3779b97f4a7c15,
		0xbf58476d1ce4e5b9,
		0x94d049bb133111eb,
	}

	for mode: i32 = 0; mode < 3; mode += 1 {
		build_scenario_map(&g_map, mode, seeds[mode])
		build_hpa_hierarchy(&g_map, &g_graph)

		checksum = fnv1a64_u64(checksum, u64(g_graph.base_portals))
		checksum = fnv1a64_u64(checksum, u64(g_graph.base_edges))

		rng := seeds[mode] ~ 0x517cc1b727220a95
		for q in 0 ..< 24 {
			rx0 := 3 + i32(splitmix64(&rng) % (MAP_W - 6))
			ry0 := 3 + i32(splitmix64(&rng) % (MAP_H - 6))
			rx1 := 3 + i32(splitmix64(&rng) % (MAP_W - 6))
			ry1 := 3 + i32(splitmix64(&rng) % (MAP_H - 6))
			sx, sy := find_walkable_near(&g_map, rx0, ry0)
			gx, gy := find_walkable_near(&g_map, rx1, ry1)
			if sx < 0 || gx < 0 do continue

			cost, plen, steps := hpa_query(&g_map, &g_graph, sx, sy, gx, gy)
			if cost >= 0 {
				checksum = fnv1a64_u64(checksum, u64(cost))
				checksum = fnv1a64_u64(checksum, u64(plen))
				checksum = fnv1a64_u64(checksum, u64(steps))
				if plen > 0 {
					checksum = fnv1a64_u64(checksum, u64(g_full_path[plen / 2]))
				}
			} else {
				checksum = fnv1a64_u64(checksum, 0xFFFF0000 + u64(q))
			}
		}
	}

	return checksum
}
