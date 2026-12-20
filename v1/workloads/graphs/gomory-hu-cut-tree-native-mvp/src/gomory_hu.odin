package main

TreeEdge :: struct {
	u: i32,
	v: i32,
	w: i32,
}

GomoryHuWorkspace :: struct {
	dinic:       DinicSolver,
	class_id:    [MAX_VERTICES]i32,
	class_size:  [MAX_VERTICES]i32,
	class_trees: [MAX_VERTICES]TreeEdge, // current contracted tree edges (indices are class IDs)
	super_id:    [MAX_VERTICES]i32,      // maps original vertex -> supernode ID in Dinic
	sub_super:   [MAX_VERTICES]i32,      // maps class ID -> supernode ID for subtree contraction
	local_idx:   [MAX_VERTICES]i32,      // maps original vertex in X -> 0..|X|-1
	cap_mat:     [MAX_VERTICES * MAX_VERTICES]i32,
	bfs_q:       [MAX_VERTICES]i32,
	out_edges:   [MAX_VERTICES]TreeEdge, // final Gomory-Hu tree edges (original vertices)
	cut_mat:     [MAX_VERTICES * MAX_VERTICES]i32, // all-pairs min-cut values from tree
}

// Builds the exact Gomory-Hu cut tree using contracted equivalence partitions
// and n-1 Dinic s-t min-cut computations.
build_gomory_hu_tree :: proc "contextless" (g: ^FlowGraph, ws: ^GomoryHuWorkspace) -> int {
	n := g.n
	if n <= 1 {
		return 0
	}

	for v := 0; v < n; v += 1 {
		ws.class_id[v] = 0
		ws.class_size[v] = 0
	}
	ws.class_size[0] = i32(n)
	num_classes := 1
	num_tree_edges := 0

	for num_classes < n {
		// 1. Pick an equivalence class X of size >= 2
		x_cid := -1
		for c := 0; c < num_classes; c += 1 {
			if ws.class_size[c] >= 2 {
				x_cid = c
				break
			}
		}
		if x_cid < 0 {
			break
		}

		// 2. Assign supernodes 0..|X|-1 to original vertices inside X, pick s and t
		x_count := 0
		s_orig := -1
		t_orig := -1
		for v := 0; v < n; v += 1 {
			if int(ws.class_id[v]) == x_cid {
				ws.local_idx[v] = i32(x_count)
				if s_orig < 0 {
					s_orig = v
				} else if t_orig < 0 {
					t_orig = v
				}
				x_count += 1
			}
		}

		// 3. Contract each connected subtree of T \ {X} into a single supernode
		fill_i32_simd(ws.sub_super[:num_classes], -1)
		ws.sub_super[x_cid] = -2 // mark X itself
		num_super := x_count

		for e_idx := 0; e_idx < num_tree_edges; e_idx += 1 {
			te := ws.class_trees[e_idx]
			nbr := -1
			if int(te.u) == x_cid {
				nbr = int(te.v)
			} else if int(te.v) == x_cid {
				nbr = int(te.u)
			}
			if nbr >= 0 && ws.sub_super[nbr] == -1 {
				sid := i32(num_super)
				num_super += 1
				qh := 0
				qt := 0
				ws.sub_super[nbr] = sid
				ws.bfs_q[qt] = i32(nbr)
				qt += 1
				for qh < qt {
					curr := int(ws.bfs_q[qh])
					qh += 1
					for k := 0; k < num_tree_edges; k += 1 {
						ke := ws.class_trees[k]
						next_c := -1
						if int(ke.u) == curr {
							next_c = int(ke.v)
						} else if int(ke.v) == curr {
							next_c = int(ke.u)
						}
						if next_c >= 0 && ws.sub_super[next_c] == -1 {
							ws.sub_super[next_c] = sid
							ws.bfs_q[qt] = i32(next_c)
							qt += 1
						}
					}
				}
			}
		}

		// Map every original vertex v to its contracted supernode ID
		for v := 0; v < n; v += 1 {
			cid := int(ws.class_id[v])
			if cid == x_cid {
				ws.super_id[v] = ws.local_idx[v]
			} else {
				ws.super_id[v] = ws.sub_super[cid]
			}
		}

		// 4. Coalesce parallel edges between supernodes and build Dinic network
		mat_len := num_super * num_super
		fill_i32_simd(ws.cap_mat[:mat_len], 0)
		for i := 0; i < g.m; i += 1 {
			e := g.edges[i]
			su := int(ws.super_id[e.u])
			sv := int(ws.super_id[e.v])
			if su != sv {
				if su > sv {
					su, sv = sv, su
				}
				ws.cap_mat[su * num_super + sv] += e.cap
			}
		}

		dinic_init(&ws.dinic, num_super)
		for su := 0; su < num_super; su += 1 {
			row := su * num_super
			for sv := su + 1; sv < num_super; sv += 1 {
				c := ws.cap_mat[row + sv]
				if c > 0 {
					dinic_add_undir(&ws.dinic, su, sv, c)
				}
			}
		}

		// 5. Compute s-t min-cut on the contracted supernode graph
		super_s := int(ws.super_id[s_orig])
		super_t := int(ws.super_id[t_orig])
		cut_val := dinic_max_flow(&ws.dinic, super_s, super_t)

		// 6. Split X into X_S (stays x_cid) and X_T (becomes new y_cid = num_classes)
		y_cid := num_classes
		num_classes += 1
		x_new_size: i32 = 0
		y_new_size: i32 = 0
		for v := 0; v < n; v += 1 {
			if int(ws.class_id[v]) == x_cid {
				sid := int(ws.super_id[v])
				if ws.dinic.level[sid] >= 0 {
					x_new_size += 1
				} else {
					ws.class_id[v] = i32(y_cid)
					y_new_size += 1
				}
			}
		}
		ws.class_size[x_cid] = x_new_size
		ws.class_size[y_cid] = y_new_size

		// 7. Reattach existing tree edges incident to X that belong to the T-side to Y
		for k := 0; k < num_tree_edges; k += 1 {
			if int(ws.class_trees[k].u) == x_cid {
				nbr := int(ws.class_trees[k].v)
				sid := int(ws.sub_super[nbr])
				if ws.dinic.level[sid] < 0 {
					ws.class_trees[k].u = i32(y_cid)
				}
			} else if int(ws.class_trees[k].v) == x_cid {
				nbr := int(ws.class_trees[k].u)
				sid := int(ws.sub_super[nbr])
				if ws.dinic.level[sid] < 0 {
					ws.class_trees[k].v = i32(y_cid)
				}
			}
		}

		// 8. Add tree edge (x_cid, y_cid, cut_val)
		ws.class_trees[num_tree_edges] = TreeEdge{i32(x_cid), i32(y_cid), cut_val}
		num_tree_edges += 1
	}

	// Map each singleton equivalence class back to its original vertex ID
	class_to_orig: [MAX_VERTICES]i32
	for v := 0; v < n; v += 1 {
		class_to_orig[ws.class_id[v]] = i32(v)
	}
	for k := 0; k < num_tree_edges; k += 1 {
		te := ws.class_trees[k]
		u := class_to_orig[te.u]
		v := class_to_orig[te.v]
		if u > v {
			u, v = v, u
		}
		ws.out_edges[k] = TreeEdge{u, v, te.w}
	}

	return num_tree_edges
}

// Populates ws.cut_mat[u*n + v] = minimum edge weight on the unique Gomory-Hu tree path between u and v.
compute_all_pairs_tree_cuts :: proc "contextless" (n: int, num_edges: int, ws: ^GomoryHuWorkspace) {
	// Build small tree adjacency
	head: [MAX_VERTICES]i32
	fill_i32_simd(head[:n], -1)
	to: [MAX_VERTICES * 2]i32
	wt: [MAX_VERTICES * 2]i32
	nxt: [MAX_VERTICES * 2]i32
	ec := 0
	for i := 0; i < num_edges; i += 1 {
		e := ws.out_edges[i]
		to[ec] = e.v
		wt[ec] = e.w
		nxt[ec] = head[e.u]
		head[e.u] = i32(ec)
		ec += 1

		to[ec] = e.u
		wt[ec] = e.w
		nxt[ec] = head[e.v]
		head[e.v] = i32(ec)
		ec += 1
	}

	INF :: i32(0x3FFFFFFF)
	fill_i32_simd(ws.cut_mat[:n * n], 0)
	for s := 0; s < n; s += 1 {
		row := s * n
		fill_i32_simd(ws.cut_mat[row : row + n], -1)
		ws.cut_mat[row + s] = INF
		qh := 0
		qt := 0
		ws.bfs_q[qt] = i32(s)
		qt += 1
		for qh < qt {
			u := int(ws.bfs_q[qh])
			qh += 1
			cur_min := ws.cut_mat[row + u]
			ei := head[u]
			for ei != -1 {
				v := int(to[ei])
				if ws.cut_mat[row + v] < 0 {
					mn := cur_min
					if wt[ei] < mn {
						mn = wt[ei]
					}
					ws.cut_mat[row + v] = mn
					ws.bfs_q[qt] = i32(v)
					qt += 1
				}
				ei = nxt[ei]
			}
		}
		ws.cut_mat[row + s] = 0
	}
}
