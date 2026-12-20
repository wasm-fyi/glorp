package main

MAX_OCTREE_NODES :: 2048
MAX_PALETTE_COLORS :: 256

OctreeNode :: struct {
	r_sum:          u64,
	g_sum:          u64,
	b_sum:          u64,
	pixel_count:    u32,
	palette_idx:    u16,
	is_leaf:        bool,
	children:       [8]i32,
	next_reducible: i32,
}

Octree :: struct {
	nodes:           [MAX_OCTREE_NODES]OctreeNode,
	reducible_heads: [8]i32,
	free_head:       i32,
	next_alloc:      i32,
	leaf_count:      u32,
	root:            i32,
}

Palette256 :: struct {
	colors: [MAX_PALETTE_COLORS][3]u8,
	count:  u16,
}

octree_alloc_node :: proc "contextless" (tree: ^Octree, leaf: bool) -> i32 {
	idx: i32 = -1
	if tree.free_head >= 0 {
		idx = tree.free_head
		tree.free_head = tree.nodes[idx].next_reducible
	} else if tree.next_alloc < MAX_OCTREE_NODES {
		idx = tree.next_alloc
		tree.next_alloc += 1
	} else {
		return -1
	}

	n := &tree.nodes[idx]
	n.r_sum = 0
	n.g_sum = 0
	n.b_sum = 0
	n.pixel_count = 0
	n.palette_idx = 0
	n.is_leaf = leaf
	n.next_reducible = -1
	for i := 0; i < 8; i += 1 {
		n.children[i] = -1
	}
	if leaf {
		tree.leaf_count += 1
	}
	return idx
}

octree_free_node :: proc "contextless" (tree: ^Octree, idx: i32) {
	tree.nodes[idx].next_reducible = tree.free_head
	tree.free_head = idx
}

octree_init :: proc "contextless" (tree: ^Octree) {
	tree.free_head = -1
	tree.next_alloc = 0
	tree.leaf_count = 0
	for i := 0; i < 8; i += 1 {
		tree.reducible_heads[i] = -1
	}
	tree.root = octree_alloc_node(tree, false)
}

octree_reduce :: proc "contextless" (tree: ^Octree) -> bool {
	level := 6
	for level >= 0 && tree.reducible_heads[level] < 0 {
		level -= 1
	}
	if level < 0 {
		return false
	}

	node_idx := tree.reducible_heads[level]
	node := &tree.nodes[node_idx]
	tree.reducible_heads[level] = node.next_reducible
	node.next_reducible = -1

	r_sum: u64 = 0
	g_sum: u64 = 0
	b_sum: u64 = 0
	count: u32 = 0
	merged_children: u32 = 0

	for i := 0; i < 8; i += 1 {
		c_idx := node.children[i]
		if c_idx >= 0 {
			c := &tree.nodes[c_idx]
			r_sum += c.r_sum
			g_sum += c.g_sum
			b_sum += c.b_sum
			count += c.pixel_count
			node.children[i] = -1
			octree_free_node(tree, c_idx)
			merged_children += 1
		}
	}

	node.is_leaf = true
	node.r_sum = r_sum
	node.g_sum = g_sum
	node.b_sum = b_sum
	node.pixel_count = count
	if merged_children > 0 {
		tree.leaf_count = tree.leaf_count - merged_children + 1
	} else {
		tree.leaf_count += 1
	}
	return true
}

octree_insert_color :: proc "contextless" (tree: ^Octree, r, g, b: u8, max_colors: u32) {
	cur_idx := tree.root
	for level := 0; level < 8; level += 1 {
		cur := &tree.nodes[cur_idx]
		if cur.is_leaf {
			cur.r_sum += u64(r)
			cur.g_sum += u64(g)
			cur.b_sum += u64(b)
			cur.pixel_count += 1
			return
		}

		shift := u32(7 - level)
		octant := (((u32(r) >> shift) & 1) << 2) |
		          (((u32(g) >> shift) & 1) << 1) |
		          ((u32(b) >> shift) & 1)

		child_idx := cur.children[octant]
		if child_idx < 0 {
			is_leaf := level == 7
			child_idx = octree_alloc_node(tree, is_leaf)
			if child_idx < 0 {
				// Pool full: reduce first, then retry allocation
				if !octree_reduce(tree) do return
				child_idx = octree_alloc_node(tree, is_leaf)
				if child_idx < 0 do return
			}
			cur.children[octant] = child_idx
			if !is_leaf {
				tree.nodes[child_idx].next_reducible = tree.reducible_heads[level]
				tree.reducible_heads[level] = child_idx
			}
		}
		cur_idx = child_idx
	}

	leaf := &tree.nodes[cur_idx]
	leaf.is_leaf = true
	leaf.r_sum += u64(r)
	leaf.g_sum += u64(g)
	leaf.b_sum += u64(b)
	leaf.pixel_count += 1

	for tree.leaf_count > max_colors {
		if !octree_reduce(tree) do break
	}
}

octree_collect_leaves :: proc "contextless" (tree: ^Octree, idx: i32, pal: ^Palette256) {
	if idx < 0 do return
	n := &tree.nodes[idx]
	if n.is_leaf {
		if n.pixel_count > 0 && int(pal.count) < MAX_PALETTE_COLORS {
			pidx := pal.count
			cnt := u64(n.pixel_count)
			pal.colors[pidx][0] = u8((n.r_sum + cnt / 2) / cnt)
			pal.colors[pidx][1] = u8((n.g_sum + cnt / 2) / cnt)
			pal.colors[pidx][2] = u8((n.b_sum + cnt / 2) / cnt)
			n.palette_idx = pidx
			pal.count += 1
		}
		return
	}
	for i := 0; i < 8; i += 1 {
		if n.children[i] >= 0 {
			octree_collect_leaves(tree, n.children[i], pal)
		}
	}
}

octree_build_palette :: proc "contextless" (tree: ^Octree, pal: ^Palette256, max_colors: u32) {
	for tree.leaf_count > max_colors {
		if !octree_reduce(tree) do break
	}
	pal.count = 0
	octree_collect_leaves(tree, tree.root, pal)
}

palette_nearest_color :: proc "contextless" (pal: ^Palette256, r, g, b: i32) -> u8 {
	best_idx: u8 = 0
	best_dist: i32 = 0x7FFFFFFF
	cnt := int(pal.count)
	for i := 0; i < cnt; i += 1 {
		dr := r - i32(pal.colors[i][0])
		dg := g - i32(pal.colors[i][1])
		db := b - i32(pal.colors[i][2])
		d := dr * dr + dg * dg + db * db
		if d < best_dist {
			best_dist = d
			best_idx = u8(i)
			if d == 0 do break
		}
	}
	return best_idx
}
