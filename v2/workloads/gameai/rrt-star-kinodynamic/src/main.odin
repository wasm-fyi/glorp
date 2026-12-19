package main

g_world: World
g_tree: PlannerTree

fnv_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h ~ v
	x *= 1099511628211
	return x
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 14695981039346656037
	rng := Rng{state = 0x517cc1b727220a95}

	for scenario := 0; scenario < 3; scenario += 1 {
		world_init(&g_world, scenario)
		res := rrt_star_plan(&g_world, &g_tree, &rng, 2400)

		checksum = fnv_u64(checksum, u64(res.nodes_used))
		checksum = fnv_u64(checksum, u64(res.rewire_count))
		checksum = fnv_u64(checksum, u64(res.parent_improve))
		checksum = fnv_u64(checksum, u64(1 if res.goal_found else 0))
		checksum = fnv_u64(checksum, u64(i32(res.best_cost * 1000.0)))
		checksum = fnv_u64(checksum, u64(i32(res.smoothed_cost * 1000.0)))
		checksum = fnv_u64(checksum, u64(res.path_len))
		checksum = fnv_u64(checksum, res.path_hash)
	}

	return checksum
}
