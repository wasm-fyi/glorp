package main

MAX_PORTALS :: 1024
MAX_EDGES :: 16384
MAX_CLUSTER_PORTALS :: 48

Portal :: struct {
	x:           i32,
	y:           i32,
	cluster_id:  i32,
	level:       i32, // 1 = L1 border, 2 = also on L2 super-cluster border
	first_edge:  i32, // linked list head into g_edges
	tmp_first:   i32, // temporary start/goal edge list head
}

AbstractEdge :: struct {
	to:    i32,
	cost:  i32,
	level: i32, // 0 = inter-cluster, 1 = intra-cluster L1, 2 = L2 super-edge
	next:  i32,
}

AbstractGraph :: struct {
	portals:         [MAX_PORTALS]Portal,
	num_portals:     i32,
	edges:           [MAX_EDGES]AbstractEdge,
	num_edges:       i32,
	base_portals:    i32,
	base_edges:      i32,
	cluster_portals: [NUM_CLUSTERS][MAX_CLUSTER_PORTALS]i32,
	cluster_counts:  [NUM_CLUSTERS]i32,
}

g_graph: AbstractGraph

graph_reset :: proc "contextless" (g: ^AbstractGraph) {
	g.num_portals = 0
	g.num_edges = 0
	g.base_portals = 0
	g.base_edges = 0
	for c in 0 ..< NUM_CLUSTERS {
		g.cluster_counts[c] = 0
	}
}

add_portal :: proc "contextless" (g: ^AbstractGraph, x, y, cluster_id, level: i32) -> i32 {
	// Check if portal already exists at (x, y) in this cluster
	cnt := g.cluster_counts[cluster_id]
	for i in 0 ..< cnt {
		pid := g.cluster_portals[cluster_id][i]
		if g.portals[pid].x == x && g.portals[pid].y == y {
			if level > g.portals[pid].level {
				g.portals[pid].level = level
			}
			return pid
		}
	}
	if g.num_portals >= MAX_PORTALS - 4 do return -1
	pid := g.num_portals
	g.num_portals += 1
	g.portals[pid] = Portal{
		x          = x,
		y          = y,
		cluster_id = cluster_id,
		level      = level,
		first_edge = -1,
		tmp_first  = -1,
	}
	if cnt < MAX_CLUSTER_PORTALS {
		g.cluster_portals[cluster_id][cnt] = pid
		g.cluster_counts[cluster_id] = cnt + 1
	}
	return pid
}

add_edge :: proc "contextless" (g: ^AbstractGraph, from, to, cost, level: i32, is_tmp: bool) {
	if from < 0 || to < 0 || g.num_edges >= MAX_EDGES do return
	eid := g.num_edges
	g.num_edges += 1
	if is_tmp {
		g.edges[eid] = AbstractEdge{
			to    = to,
			cost  = cost,
			level = level,
			next  = g.portals[from].tmp_first,
		}
		g.portals[from].tmp_first = eid
	} else {
		g.edges[eid] = AbstractEdge{
			to    = to,
			cost  = cost,
			level = level,
			next  = g.portals[from].first_edge,
		}
		g.portals[from].first_edge = eid
	}
}

cluster_of :: proc "contextless" (x, y: i32) -> i32 {
	cx := x / CLUSTER_SZ
	cy := y / CLUSTER_SZ
	return cy * CLUSTERS_X + cx
}

cluster_bounds :: proc "contextless" (cid: i32) -> (i32, i32, i32, i32) {
	cx := cid % CLUSTERS_X
	cy := cid / CLUSTERS_X
	return cx * CLUSTER_SZ, cy * CLUSTER_SZ, (cx + 1) * CLUSTER_SZ, (cy + 1) * CLUSTER_SZ
}

// Identifies border portals along horizontal & vertical cluster boundaries and builds
// inter-cluster and intra-cluster L1 + L2 abstract edges.
build_hpa_hierarchy :: proc "contextless" (m: ^GridMap, g: ^AbstractGraph) {
	graph_reset(g)

	// 1. Vertical borders between cluster (cx, cy) and (cx+1, cy)
	for cy: i32 = 0; cy < CLUSTERS_Y; cy += 1 {
		for cx: i32 = 0; cx < CLUSTERS_X - 1; cx += 1 {
			x_left := (cx + 1) * CLUSTER_SZ - 1
			x_right := x_left + 1
			c_left := cy * CLUSTERS_X + cx
			c_right := cy * CLUSTERS_X + cx + 1
			lvl: i32 = ((cx + 1) % (SUPER_SZ / CLUSTER_SZ) == 0) ? 2 : 1

			y0 := cy * CLUSTER_SZ
			y := y0
			for y < y0 + CLUSTER_SZ {
				if m.cost[y * MAP_W + x_left] == 0 || m.cost[y * MAP_W + x_right] == 0 {
					y += 1
					continue
				}
				span_start := y
				for y < y0 + CLUSTER_SZ && m.cost[y * MAP_W + x_left] != 0 && m.cost[y * MAP_W + x_right] != 0 {
					y += 1
				}
				span_len := y - span_start
				if span_len <= 5 {
					mid := span_start + span_len / 2
					p1 := add_portal(g, x_left, mid, c_left, lvl)
					p2 := add_portal(g, x_right, mid, c_right, lvl)
					step_c := (i32(m.cost[mid * MAP_W + x_left]) + i32(m.cost[mid * MAP_W + x_right])) / 2
					add_edge(g, p1, p2, step_c, 0, false)
					add_edge(g, p2, p1, step_c, 0, false)
				} else {
					y_a := span_start
					y_b := y - 1
					p1a := add_portal(g, x_left, y_a, c_left, lvl)
					p2a := add_portal(g, x_right, y_a, c_right, lvl)
					ca := (i32(m.cost[y_a * MAP_W + x_left]) + i32(m.cost[y_a * MAP_W + x_right])) / 2
					add_edge(g, p1a, p2a, ca, 0, false)
					add_edge(g, p2a, p1a, ca, 0, false)

					p1b := add_portal(g, x_left, y_b, c_left, lvl)
					p2b := add_portal(g, x_right, y_b, c_right, lvl)
					cb := (i32(m.cost[y_b * MAP_W + x_left]) + i32(m.cost[y_b * MAP_W + x_right])) / 2
					add_edge(g, p1b, p2b, cb, 0, false)
					add_edge(g, p2b, p1b, cb, 0, false)
				}
			}
		}
	}

	// 2. Horizontal borders between cluster (cx, cy) and (cx, cy+1)
	for cy: i32 = 0; cy < CLUSTERS_Y - 1; cy += 1 {
		for cx: i32 = 0; cx < CLUSTERS_X; cx += 1 {
			y_top := (cy + 1) * CLUSTER_SZ - 1
			y_bot := y_top + 1
			c_top := cy * CLUSTERS_X + cx
			c_bot := (cy + 1) * CLUSTERS_X + cx
			lvl: i32 = ((cy + 1) % (SUPER_SZ / CLUSTER_SZ) == 0) ? 2 : 1

			x0 := cx * CLUSTER_SZ
			x := x0
			for x < x0 + CLUSTER_SZ {
				if m.cost[y_top * MAP_W + x] == 0 || m.cost[y_bot * MAP_W + x] == 0 {
					x += 1
					continue
				}
				span_start := x
				for x < x0 + CLUSTER_SZ && m.cost[y_top * MAP_W + x] != 0 && m.cost[y_bot * MAP_W + x] != 0 {
					x += 1
				}
				span_len := x - span_start
				if span_len <= 5 {
					mid := span_start + span_len / 2
					p1 := add_portal(g, mid, y_top, c_top, lvl)
					p2 := add_portal(g, mid, y_bot, c_bot, lvl)
					step_c := (i32(m.cost[y_top * MAP_W + mid]) + i32(m.cost[y_bot * MAP_W + mid])) / 2
					add_edge(g, p1, p2, step_c, 0, false)
					add_edge(g, p2, p1, step_c, 0, false)
				} else {
					x_a := span_start
					x_b := x - 1
					p1a := add_portal(g, x_a, y_top, c_top, lvl)
					p2a := add_portal(g, x_a, y_bot, c_bot, lvl)
					ca := (i32(m.cost[y_top * MAP_W + x_a]) + i32(m.cost[y_bot * MAP_W + x_a])) / 2
					add_edge(g, p1a, p2a, ca, 0, false)
					add_edge(g, p2a, p1a, ca, 0, false)

					p1b := add_portal(g, x_b, y_top, c_top, lvl)
					p2b := add_portal(g, x_b, y_bot, c_bot, lvl)
					cb := (i32(m.cost[y_top * MAP_W + x_b]) + i32(m.cost[y_bot * MAP_W + x_b])) / 2
					add_edge(g, p1b, p2b, cb, 0, false)
					add_edge(g, p2b, p1b, cb, 0, false)
				}
			}
		}
	}

	// 3. Precompute exact intra-cluster all-pairs shortest path edges via bounded local A*
	for cid in 0 ..< NUM_CLUSTERS {
		min_x, min_y, max_x, max_y := cluster_bounds(i32(cid))
		cnt := g.cluster_counts[cid]
		for i in 0 ..< cnt {
			p1 := g.cluster_portals[cid][i]
			for j := i + 1; j < cnt; j += 1 {
				p2 := g.cluster_portals[cid][j]
				cost := bounded_astar(
					m,
					g.portals[p1].x, g.portals[p1].y,
					g.portals[p2].x, g.portals[p2].y,
					min_x, min_y, max_x, max_y,
					nil, nil,
				)
				if cost >= 0 {
					add_edge(g, p1, p2, cost, 1, false)
					add_edge(g, p2, p1, cost, 1, false)
				}
			}
		}
	}

	g.base_portals = g.num_portals
	g.base_edges = g.num_edges
}
