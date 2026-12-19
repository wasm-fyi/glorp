package main

import "core:math"

fnv1a_u64 :: #force_inline proc "contextless" (h, v: u64) -> u64 {
	x := h ~ v
	return x * 1099511628211
}

add_rect :: proc "contextless" (lvl: ^Level, x0, y0, x1, y1: f32, one_way := false, hazard := false) {
	if lvl.num_rects < MAX_PLATFORMS {
		lvl.rects[lvl.num_rects] = Rect{x0 = x0, y0 = y0, x1 = x1, y1 = y1, one_way = one_way, hazard = hazard}
		lvl.num_rects += 1
	}
}

add_mover :: proc "contextless" (lvl: ^Level, bx, by, w, h, ax, ay: f32, period, phase: i32) {
	if lvl.num_movers < MAX_MOVERS {
		lvl.movers[lvl.num_movers] = MovingPlatform{
			base_x = bx, base_y = by, w = w, h = h,
			amp_x = ax, amp_y = ay,
			period_ticks = period, phase_ticks = phase,
		}
		lvl.num_movers += 1
	}
}

// Level 1: Low-ceiling trap forcing side detour instead of direct jump
make_ceiling_trap_level :: proc "contextless" () -> Level {
	lvl := Level{width_px = 640.0, height_px = 420.0}
	add_rect(&lvl, 0, 0, 640, 32)                     // Ground floor
	add_rect(&lvl, 180, 32, 230, 140)                 // Central wall
	add_rect(&lvl, 140, 115, 270, 145)                // Low ceiling blocking high jump directly over wall!
	add_rect(&lvl, 40, 96, 130, 112, one_way = true)  // Left climb step
	add_rect(&lvl, 90, 180, 320, 198, one_way = true) // Upper bridge over ceiling
	add_rect(&lvl, 340, 96, 440, 112, one_way = true) // Right descent step
	add_rect(&lvl, 470, 32, 620, 64)                  // Goal dais
	return lvl
}

// Level 2: Vertical Tower Climb with Alternating One-Way Ledges & Spikes
make_tower_level :: proc "contextless" () -> Level {
	lvl := Level{width_px = 520.0, height_px = 640.0}
	add_rect(&lvl, 0, 0, 520, 32)
	add_rect(&lvl, 210, 32, 290, 44, hazard = true)   // Lava pit in center
	add_rect(&lvl, 340, 96, 470, 114, one_way = true)
	add_rect(&lvl, 120, 170, 260, 188, one_way = true)
	add_rect(&lvl, 310, 248, 450, 266, one_way = true)
	add_rect(&lvl, 80, 326, 220, 344, one_way = true)
	add_rect(&lvl, 260, 404, 410, 422, one_way = true)
	add_rect(&lvl, 60, 480, 200, 504)                 // Top summit platform
	return lvl
}

// Level 3: Dynamic Moving-Platform Chasm Gauntlet
make_gauntlet_level :: proc "contextless" () -> Level {
	lvl := Level{width_px = 960.0, height_px = 480.0}
	add_rect(&lvl, 0, 0, 210, 64)                     // Start cliff
	add_rect(&lvl, 210, 0, 740, 20, hazard = true)    // Bottom chasm hazard
	add_mover(&lvl, 230, 56, 76, 16, 125, 0, 120, 0)  // Moving bridge 1 (horizontal)
	add_rect(&lvl, 430, 64, 540, 88)                  // Mid-chasm island
	add_mover(&lvl, 565, 72, 72, 16, 95, 75, 140, 35) // Moving elevator 2 (diagonal!)
	add_rect(&lvl, 750, 140, 950, 168)                // High goal cliff
	add_rect(&lvl, 760, 230, 880, 248, one_way = true)
	return lvl
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037
	graph: NavGraph

	// --- Scenario 1: Ceiling Trap & Detour ---
	lvl1 := make_ceiling_trap_level()
	build_reachability_graph(&lvl1, &graph)
	s1 := nearest_node_on_plat(&graph, 0, 40.0, 32.0)
	g1 := nearest_node_on_plat(&graph, 6, 560.0, 64.0)
	p1 := astar_plan_path(&graph, s1, g1)
	if !p1.found || p1.edge_count < 3 { return 0xDEAD0001 }

	h = fnv1a_u64(h, u64(graph.num_nodes))
	h = fnv1a_u64(h, u64(graph.num_edges))
	h = fnv1a_u64(h, u64(p1.total_ticks))
	h = fnv1a_u64(h, u64(p1.edge_count))
	for i in 0..<p1.edge_count {
		ed := p1.edges[i]
		h = fnv1a_u64(h, u64(ed.from) | (u64(ed.to) << 16) | (u64(ed.kind) << 32))
		h = fnv1a_u64(h, u64(ed.cost_ticks))
	}

	// --- Scenario 2: Vertical Tower Climb ---
	lvl2 := make_tower_level()
	build_reachability_graph(&lvl2, &graph)
	s2 := nearest_node_on_plat(&graph, 0, 60.0, 32.0)
	g2 := nearest_node_on_plat(&graph, 7, 130.0, 504.0)
	p2 := astar_plan_path(&graph, s2, g2)
	if !p2.found || p2.edge_count < 5 { return 0xDEAD0002 }

	// Verify ballistic jump edges actually clear physics in live simulation
	for i in 0..<p2.edge_count {
		ed := p2.edges[i]
		if ed.kind == .Jump || ed.kind == .Drop {
			u := graph.nodes[ed.from]
			sx := u.x
			if ed.kind == .Drop {
				sx += 12.0 if ed.vx > 0.0 else -12.0
			}
			sim := simulate_ballistic_arc(&lvl2, sx, u.y, ed.vx, ed.vy, -1, 120)
			if !sim.landed || sim.plat_idx != graph.nodes[ed.to].plat_idx {
				return 0xDEAD0003
			}
		}
		h = fnv1a_u64(h, u64(ed.from) | (u64(ed.to) << 16) | (u64(ed.kind) << 32))
		h = fnv1a_u64(h, u64(ed.cost_ticks))
	}
	h = fnv1a_u64(h, u64(graph.num_nodes))
	h = fnv1a_u64(h, u64(graph.num_edges))
	h = fnv1a_u64(h, u64(p2.total_ticks))

	// --- Scenario 3: Moving-Platform Chasm Gauntlet ---
	lvl3 := make_gauntlet_level()
	build_reachability_graph(&lvl3, &graph)
	s3 := nearest_node_on_plat(&graph, 0, 60.0, 64.0)
	g3 := nearest_node_on_plat(&graph, 3, 860.0, 168.0)
	p3 := astar_plan_path(&graph, s3, g3)
	if !p3.found || p3.edge_count < 3 { return 0xDEAD0004 }

	h = fnv1a_u64(h, u64(graph.num_nodes))
	h = fnv1a_u64(h, u64(graph.num_edges))
	h = fnv1a_u64(h, u64(p3.total_ticks))
	h = fnv1a_u64(h, u64(p3.expanded_nodes))
	for i in 0..<p3.edge_count {
		ed := p3.edges[i]
		h = fnv1a_u64(h, u64(ed.from) | (u64(ed.to) << 16) | (u64(ed.kind) << 32))
		h = fnv1a_u64(h, u64(ed.wait_ticks) | (u64(ed.cost_ticks) << 16))
	}

	// Verify reachability symmetry doesn't break high-node vs low-node cost ordering
	if math.abs(graph.nodes[g3].y - 168.0) > 1.0 { return 0xDEAD0005 }
	return h
}
