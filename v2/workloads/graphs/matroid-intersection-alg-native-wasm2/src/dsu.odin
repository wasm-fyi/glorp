package main

DSU :: struct {
	parent: [MAX_V]u16,
	rank:   [MAX_V]u8,
	comps:  u32,
}

dsu_init :: proc "contextless" (d: ^DSU, n: u32) {
	for i: u32 = 0; i < n; i += 1 {
		d.parent[i] = u16(i)
		d.rank[i] = 0
	}
	d.comps = n
}

dsu_find :: proc "contextless" (d: ^DSU, x: u16) -> u16 {
	root := x
	for d.parent[root] != root {
		root = d.parent[root]
	}
	curr := x
	for curr != root {
		nxt := d.parent[curr]
		d.parent[curr] = root
		curr = nxt
	}
	return root
}

dsu_union :: proc "contextless" (d: ^DSU, a, b: u16) -> bool {
	ra := dsu_find(d, a)
	rb := dsu_find(d, b)
	if ra == rb {
		return false
	}
	if d.rank[ra] < d.rank[rb] {
		d.parent[ra] = rb
	} else if d.rank[ra] > d.rank[rb] {
		d.parent[rb] = ra
	} else {
		d.parent[rb] = ra
		d.rank[ra] += 1
	}
	d.comps -= 1
	return true
}

// Rooted forest structure of the current acyclic edge set I for O(1) fundamental-circuit queries.
Forest_State :: struct {
	head:        [MAX_V]i32,
	adj_to:      [2 * MAX_V]u16,
	adj_eid:     [2 * MAX_V]u16,
	adj_next:    [2 * MAX_V]i32,
	comp:        [MAX_V]u16,
	tin:         [MAX_V]u16,
	tout:        [MAX_V]u16,
	edge_child:  [MAX_E]u16,
	dfs_stack_v: [MAX_V]u16,
	dfs_stack_e: [MAX_V]i32, // current adj index on stack
	dfs_parent:  [MAX_V]u16,
}

g_forest: Forest_State

build_rooted_forest :: proc "contextless" (inst: ^Matroid_Instance, in_I: ^[MAX_E]bool) {
	n := inst.num_v
	m := inst.num_e
	for v: u32 = 0; v < n; v += 1 {
		g_forest.head[v] = -1
		g_forest.comp[v] = 0xFFFF
		g_forest.tin[v] = 0
		g_forest.tout[v] = 0
	}

	ptr: i32 = 0
	for eid: u32 = 0; eid < m; eid += 1 {
		if !in_I[eid] {
			continue
		}
		u := inst.edges[eid].u
		v := inst.edges[eid].v
		g_forest.adj_to[ptr] = v
		g_forest.adj_eid[ptr] = u16(eid)
		g_forest.adj_next[ptr] = g_forest.head[u]
		g_forest.head[u] = ptr
		ptr += 1

		g_forest.adj_to[ptr] = u
		g_forest.adj_eid[ptr] = u16(eid)
		g_forest.adj_next[ptr] = g_forest.head[v]
		g_forest.head[v] = ptr
		ptr += 1
	}

	timer: u16 = 0
	comp_id: u16 = 0
	for root: u32 = 0; root < n; root += 1 {
		if g_forest.comp[root] != 0xFFFF {
			continue
		}
		sp: i32 = 0
		g_forest.dfs_stack_v[0] = u16(root)
		g_forest.dfs_stack_e[0] = g_forest.head[root]
		g_forest.dfs_parent[0] = 0xFFFF
		g_forest.comp[root] = comp_id
		g_forest.tin[root] = timer
		timer += 1

		for sp >= 0 {
			u := g_forest.dfs_stack_v[sp]
			it := g_forest.dfs_stack_e[sp]
			if it != -1 {
				g_forest.dfs_stack_e[sp] = g_forest.adj_next[it]
				v := g_forest.adj_to[it]
				if v != g_forest.dfs_parent[sp] {
					eid := g_forest.adj_eid[it]
					g_forest.edge_child[eid] = v
					g_forest.comp[v] = comp_id
					g_forest.tin[v] = timer
					timer += 1
					sp += 1
					g_forest.dfs_stack_v[sp] = v
					g_forest.dfs_stack_e[sp] = g_forest.head[v]
					g_forest.dfs_parent[sp] = u
				}
			} else {
				g_forest.tout[u] = timer - 1
				sp -= 1
			}
		}
		comp_id += 1
	}
}

in_subtree :: proc "contextless" (child, node: u16) -> bool {
	return g_forest.tin[child] <= g_forest.tin[node] && g_forest.tin[node] <= g_forest.tout[child]
}

edge_on_cycle :: proc "contextless" (edge_in_I: u16, u, v: u16) -> bool {
	c := g_forest.edge_child[edge_in_I]
	return in_subtree(c, u) != in_subtree(c, v)
}
