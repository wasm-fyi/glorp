package main

import "core:math"

MAX_NODES :: 256
MAX_EDGES :: 2048

EdgeKind :: enum u8 {
	Walk       = 0,
	Jump       = 1,
	Drop       = 2,
	MoverWait  = 3,
}

NavNode :: struct {
	x, y:      f32,
	plat_idx:  i32, // static rect index, or 1000 + mover index
	is_ledge:  bool,
}

NavEdge :: struct {
	from, to:   i32,
	kind:       EdgeKind,
	vx, vy:     f32,
	wait_ticks: i32,
	cost_ticks: i32,
}

NavGraph :: struct {
	nodes:      [MAX_NODES]NavNode,
	num_nodes:  i32,
	edges:      [MAX_EDGES]NavEdge,
	num_edges:  i32,
	head:       [MAX_NODES]i32,
	next_edge:  [MAX_EDGES]i32,
}

add_node :: proc "contextless" (g: ^NavGraph, x, y: f32, plat_idx: i32, is_ledge: bool) -> i32 {
	// Deduplicate nearby nodes on same platform
	for i in 0..<g.num_nodes {
		if g.nodes[i].plat_idx == plat_idx &&
		   math.abs(g.nodes[i].x - x) < 10.0 &&
		   math.abs(g.nodes[i].y - y) < 4.0 {
			return i
		}
	}
	if g.num_nodes >= MAX_NODES { return -1 }
	idx := g.num_nodes
	g.nodes[idx] = NavNode{x = x, y = y, plat_idx = plat_idx, is_ledge = is_ledge}
	g.head[idx] = -1
	g.num_nodes += 1
	return idx
}

add_edge :: proc "contextless" (
	g: ^NavGraph,
	from, to: i32,
	kind: EdgeKind,
	vx, vy: f32,
	wait_ticks, cost_ticks: i32,
) {
	if from < 0 || to < 0 || from == to || g.num_edges >= MAX_EDGES { return }
	// Keep fastest edge if duplicate (from, to, kind)
	e := g.head[from]
	for e >= 0 {
		if g.edges[e].to == to && g.edges[e].kind == kind {
			if cost_ticks < g.edges[e].cost_ticks {
				g.edges[e].vx = vx
				g.edges[e].vy = vy
				g.edges[e].wait_ticks = wait_ticks
				g.edges[e].cost_ticks = cost_ticks
			}
			return
		}
		e = g.next_edge[e]
	}
	ei := g.num_edges
	g.edges[ei] = NavEdge{
		from = from,
		to = to,
		kind = kind,
		vx = vx,
		vy = vy,
		wait_ticks = wait_ticks,
		cost_ticks = cost_ticks,
	}
	g.next_edge[ei] = g.head[from]
	g.head[from] = ei
	g.num_edges += 1
}

nearest_node_on_plat :: proc "contextless" (g: ^NavGraph, plat_idx: i32, x, y: f32) -> i32 {
	best: i32 = -1
	best_dx: f32 = 1.0e9
	for i in 0..<g.num_nodes {
		if g.nodes[i].plat_idx == plat_idx && math.abs(g.nodes[i].y - y) < 6.0 {
			dx := math.abs(g.nodes[i].x - x)
			if dx < best_dx {
				best_dx = dx
				best = i
			}
		}
	}
	return best
}

build_reachability_graph :: proc "contextless" (lvl: ^Level, g: ^NavGraph) {
	g.num_nodes = 0
	g.num_edges = 0

	// 1. Sample walkable surface nodes along every non-hazard static platform
	for pi in 0..<lvl.num_rects {
		r := lvl.rects[pi]
		if r.hazard { continue }
		width := r.x1 - r.x0
		if width < PLAYER_HW * 2.0 { continue }

		x_min := r.x0 + PLAYER_HW
		x_max := r.x1 - PLAYER_HW
		steps := i32(math.max(2.0, math.ceil((x_max - x_min) / 48.0) + 1.0))

		prev_node: i32 = -1
		for s in 0..<steps {
			t := f32(s) / f32(steps - 1) if steps > 1 else 0.5
			nx := x_min + (x_max - x_min) * t
			haz := false
			if collides_solid(lvl, nx - PLAYER_HW + 1.0, r.y1 + 1.0, nx + PLAYER_HW - 1.0, r.y1 + PLAYER_H, &haz) {
				prev_node = -1
				continue
			}
			is_ledge := (s == 0) || (s == steps - 1)
			nid := add_node(g, nx, r.y1, pi, is_ledge)
			if nid >= 0 && prev_node >= 0 {
				walk_ticks := i32(math.ceil(math.abs(g.nodes[nid].x - g.nodes[prev_node].x) / (RUN_VX * DT)))
				add_edge(g, prev_node, nid, .Walk, RUN_VX, 0.0, 0, walk_ticks)
				add_edge(g, nid, prev_node, .Walk, -RUN_VX, 0.0, 0, walk_ticks)
			}
			prev_node = nid
		}
	}

	// Add anchor nodes at midpoint of moving platforms (in their base/end phases)
	for mi in 0..<lvl.num_movers {
		mp := lvl.movers[mi]
		cx0 := mp.base_x + mp.w * 0.5
		cy0 := mp.base_y + mp.h
		n0 := add_node(g, cx0, cy0, 1000 + mi, true)
		cx1 := mp.base_x + mp.amp_x + mp.w * 0.5
		cy1 := mp.base_y + mp.amp_y + mp.h
		n1 := add_node(g, cx1, cy1, 1000 + mi, true)
		if n0 >= 0 && n1 >= 0 && n0 != n1 {
			half_p := mp.period_ticks / 2
			add_edge(g, n0, n1, .MoverWait, 0.0, 0.0, 0, half_p)
			add_edge(g, n1, n0, .MoverWait, 0.0, 0.0, 0, half_p)
		}
	}

	// 2. Sweep ballistic jump & drop arcs from every static node
	vx_samples := [6]f32{-RUN_VX, -0.55 * RUN_VX, 0.0, 0.55 * RUN_VX, RUN_VX, 0.8 * RUN_VX}
	vy_samples := [3]f32{0.0, SHORT_HOP_VY, JUMP_VY}

	static_nodes := g.num_nodes
	for u in 0..<static_nodes {
		nu := g.nodes[u]
		if nu.plat_idx >= 1000 { continue }

		for vy_i in 0..<3 {
			vy := vy_samples[vy_i]
			for vx_i in 0..<6 {
				vx := vx_samples[vx_i]
				if vy == 0.0 && !nu.is_ledge { continue }
				if vy == 0.0 && vx == 0.0 { continue }

				// Only drop off edges in outward direction
				sx := nu.x
				if vy == 0.0 {
					sx += 12.0 if vx > 0.0 else -12.0
				}

				sim := simulate_ballistic_arc(lvl, sx, nu.y, vx, vy, -1, 120)
				if !sim.landed || sim.plat_idx >= 1000 { continue }
				if sim.plat_idx == nu.plat_idx && math.abs(sim.end_x - nu.x) < 16.0 { continue }

				v := nearest_node_on_plat(g, sim.plat_idx, sim.end_x, sim.end_y)
				if v >= 0 && v != u {
					// Add extra walk ticks from exact landing spot to node v
					walk_adj := i32(math.ceil(math.abs(g.nodes[v].x - sim.end_x) / (RUN_VX * DT)))
					kind := EdgeKind.Drop if vy == 0.0 else EdgeKind.Jump
					add_edge(g, u, v, kind, vx, vy, 0, sim.ticks + walk_adj)
				}
			}
		}

		// 3. Check jumps onto / off moving platforms across sampled phases
		for mi in 0..<lvl.num_movers {
			mp := lvl.movers[mi]
			for phase_step in 0..<6 {
				wait_t := (mp.period_ticks * i32(phase_step)) / 6
				for vy_i in 1..<3 {
					vy := vy_samples[vy_i]
					for vx_i in 0..<6 {
						vx := vx_samples[vx_i]
						if vx == 0.0 { continue }
						sim := simulate_ballistic_arc(lvl, nu.x, nu.y, vx, vy, wait_t, 95)
						if sim.landed && sim.plat_idx == 1000 + mi {
							// Connect to nearest mover anchor node
							best_m: i32 = -1
							best_d: f32 = 1.0e9
							for k in 0..<g.num_nodes {
								if g.nodes[k].plat_idx == sim.plat_idx {
									d := math.abs(g.nodes[k].x - sim.end_x) + math.abs(g.nodes[k].y - sim.end_y)
									if d < best_d {
										best_d = d
										best_m = k
									}
								}
							}
							if best_m >= 0 {
								add_edge(g, u, best_m, .Jump, vx, vy, wait_t, wait_t + sim.ticks)
							}
						}
					}
				}
			}
		}
	}

	// Moving platform exit jumps back onto static platforms
	for u in 0..<static_nodes {
		nu := g.nodes[u]
		if nu.plat_idx < 1000 { continue }
		for vy_i in 1..<3 {
			vy := vy_samples[vy_i]
			for vx_i in 0..<6 {
				vx := vx_samples[vx_i]
				if vx == 0.0 { continue }
				sim := simulate_ballistic_arc(lvl, nu.x, nu.y, vx, vy, -1, 110)
				if sim.landed && sim.plat_idx < 1000 {
					v := nearest_node_on_plat(g, sim.plat_idx, sim.end_x, sim.end_y)
					if v >= 0 {
						walk_adj := i32(math.ceil(math.abs(g.nodes[v].x - sim.end_x) / (RUN_VX * DT)))
						add_edge(g, u, v, .Jump, vx, vy, 0, sim.ticks + walk_adj)
					}
				}
			}
		}
	}
}
