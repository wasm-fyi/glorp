package main

import "core:math"

PathPlan :: struct {
	found:          bool,
	total_ticks:    i32,
	expanded_nodes: i32,
	edge_count:     i32,
	edges:          [64]NavEdge,
}

AStarHeapItem :: struct {
	node: i32,
	f:    f32,
}

heap_push :: proc "contextless" (h: ^[MAX_NODES]AStarHeapItem, sz: ^i32, item: AStarHeapItem) {
	i := sz^
	h[i] = item
	sz^ += 1
	for i > 0 {
		p := (i - 1) >> 1
		if h[p].f <= h[i].f { break }
		h[p], h[i] = h[i], h[p]
		i = p
	}
}

heap_pop :: proc "contextless" (h: ^[MAX_NODES]AStarHeapItem, sz: ^i32) -> AStarHeapItem {
	top := h[0]
	sz^ -= 1
	if sz^ > 0 {
		h[0] = h[sz^]
		i: i32 = 0
		for {
			l := (i << 1) + 1
			r := l + 1
			sm := i
			if l < sz^ && h[l].f < h[sm].f { sm = l }
			if r < sz^ && h[r].f < h[sm].f { sm = r }
			if sm == i { break }
			h[i], h[sm] = h[sm], h[i]
			i = sm
		}
	}
	return top
}

heuristic_ticks :: #force_inline proc "contextless" (a, b: NavNode) -> f32 {
	dx := math.abs(b.x - a.x)
	dy := math.abs(b.y - a.y)
	// Admissible lower-bound ticks assuming max combined horizontal/vertical travel
	return math.sqrt(dx * dx + dy * dy) / (650.0 * DT)
}

astar_plan_path :: proc "contextless" (g: ^NavGraph, start_node, goal_node: i32) -> PathPlan {
	if start_node < 0 || goal_node < 0 { return PathPlan{found = false} }

	g_score: [MAX_NODES]i32
	parent_node: [MAX_NODES]i32
	parent_edge: [MAX_NODES]i32
	closed: [MAX_NODES]bool
	for i in 0..<g.num_nodes {
		g_score[i] = 0x3FFFFFFF
		parent_node[i] = -1
		parent_edge[i] = -1
	}

	g_score[start_node] = 0
	heap: [MAX_NODES]AStarHeapItem
	hsz: i32 = 0
	heap_push(&heap, &hsz, AStarHeapItem{
		node = start_node,
		f = heuristic_ticks(g.nodes[start_node], g.nodes[goal_node]),
	})

	expanded: i32 = 0
	found := false

	for hsz > 0 {
		cur := heap_pop(&heap, &hsz)
		u := cur.node
		if closed[u] { continue }
		closed[u] = true
		expanded += 1
		if u == goal_node {
			found = true
			break
		}

		ei := g.head[u]
		for ei >= 0 {
			ed := g.edges[ei]
			v := ed.to
			if !closed[v] {
				cand := g_score[u] + ed.cost_ticks
				if cand < g_score[v] {
					g_score[v] = cand
					parent_node[v] = u
					parent_edge[v] = ei
					f := f32(cand) + heuristic_ticks(g.nodes[v], g.nodes[goal_node])
					heap_push(&heap, &hsz, AStarHeapItem{node = v, f = f})
				}
			}
			ei = g.next_edge[ei]
		}
	}

	if !found { return PathPlan{found = false, expanded_nodes = expanded} }

	rev: [64]i32
	rc: i32 = 0
	cur := goal_node
	for cur >= 0 && parent_edge[cur] >= 0 && rc < 64 {
		rev[rc] = parent_edge[cur]
		rc += 1
		cur = parent_node[cur]
	}

	plan := PathPlan{
		found = true,
		total_ticks = g_score[goal_node],
		expanded_nodes = expanded,
		edge_count = rc,
	}
	for i in 0..<rc {
		plan.edges[i] = g.edges[rev[rc - 1 - i]]
	}
	return plan
}
