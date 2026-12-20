package main

MAX_POINTS :: 1024
KNN_K :: 8

KdNode :: struct {
	pt_idx:    i32,
	axis:      u8,
	split_val: f32,
	left:      i32,
	right:     i32,
}

KdTree :: struct {
	nodes:     [MAX_POINTS]KdNode,
	perm:      [MAX_POINTS]i32,
	root:      i32,
	num_nodes: i32,
}

BuildTask :: struct {
	lo:     i32,
	hi:     i32,
	parent: i32,
	side:   u8,
}

kd_quickselect :: proc "contextless" (pts: []Vec3, perm: ^[MAX_POINTS]i32, lo, hi, k, axis: i32) {
	l := lo
	r := hi
	for l < r {
		mid := l + ((r - l) >> 1)
		tmp := perm[mid]
		perm[mid] = perm[r]
		perm[r] = tmp
		piv := pts[perm[r]][axis]
		store := l
		for i := l; i < r; i += 1 {
			if pts[perm[i]][axis] < piv {
				t2 := perm[store]
				perm[store] = perm[i]
				perm[i] = t2
				store += 1
			}
		}
		t3 := perm[store]
		perm[store] = perm[r]
		perm[r] = t3
		if store == k {
			return
		}
		if store < k {
			l = store + 1
		} else {
			r = store - 1
		}
	}
}

kd_choose_axis :: proc "contextless" (pts: []Vec3, perm: ^[MAX_POINTS]i32, lo, hi: i32) -> i32 {
	mn := Vec3{1e9, 1e9, 1e9}
	mx := Vec3{-1e9, -1e9, -1e9}
	for i := lo; i <= hi; i += 1 {
		p := pts[perm[i]]
		for a in 0 ..< 3 {
			if p[a] < mn[a] do mn[a] = p[a]
			if p[a] > mx[a] do mx[a] = p[a]
		}
	}
	span := mx - mn
	if span[0] >= span[1] && span[0] >= span[2] do return 0
	if span[1] >= span[2] do return 1
	return 2
}

kd_build :: proc "contextless" (tree: ^KdTree, pts: []Vec3, count: i32) {
	tree.num_nodes = 0
	tree.root = -1
	if count <= 0 do return

	for i in 0 ..< count {
		tree.perm[i] = i
	}

	stack: [MAX_POINTS]BuildTask
	sp: i32 = 0
	stack[0] = BuildTask{lo = 0, hi = count - 1, parent = -1, side = 0}
	sp = 1

	for sp > 0 {
		sp -= 1
		task := stack[sp]
		axis := kd_choose_axis(pts, &tree.perm, task.lo, task.hi)
		mid := task.lo + ((task.hi - task.lo) >> 1)
		kd_quickselect(pts, &tree.perm, task.lo, task.hi, mid, axis)

		nid := tree.num_nodes
		tree.num_nodes += 1
		pt_idx := tree.perm[mid]
		tree.nodes[nid] = KdNode{
			pt_idx = pt_idx,
			axis = u8(axis),
			split_val = pts[pt_idx][axis],
			left = -1,
			right = -1,
		}
		if task.parent < 0 {
			tree.root = nid
		} else if task.side == 0 {
			tree.nodes[task.parent].left = nid
		} else {
			tree.nodes[task.parent].right = nid
		}

		if mid + 1 <= task.hi {
			stack[sp] = BuildTask{lo = mid + 1, hi = task.hi, parent = nid, side = 1}
			sp += 1
		}
		if task.lo <= mid - 1 {
			stack[sp] = BuildTask{lo = task.lo, hi = mid - 1, parent = nid, side = 0}
			sp += 1
		}
	}
}

kd_nearest :: proc "contextless" (tree: ^KdTree, pts: []Vec3, q: Vec3) -> (i32, f32) {
	if tree.root < 0 do return -1, 1e9
	stack: [128]i32
	sp: i32 = 0
	stack[0] = tree.root
	sp = 1

	best_idx: i32 = -1
	best_d2: f32 = 1e18

	for sp > 0 {
		sp -= 1
		nid := stack[sp]
		node := tree.nodes[nid]
		p := pts[node.pt_idx]
		d := q - p
		d2 := dot3(d, d)
		if d2 < best_d2 {
			best_d2 = d2
			best_idx = node.pt_idx
		}
		diff := q[node.axis] - node.split_val
		near_c := diff <= 0.0 ? node.left : node.right
		far_c := diff <= 0.0 ? node.right : node.left

		if far_c >= 0 && diff * diff < best_d2 && sp < 127 {
			stack[sp] = far_c
			sp += 1
		}
		if near_c >= 0 && sp < 127 {
			stack[sp] = near_c
			sp += 1
		}
	}
	return best_idx, best_d2
}

kd_knn :: proc "contextless" (tree: ^KdTree, pts: []Vec3, q: Vec3, out_idx: ^[KNN_K]i32) {
	out_d2: [KNN_K]f32
	for i in 0 ..< KNN_K {
		out_idx[i] = -1
		out_d2[i] = 1e18
	}
	if tree.root < 0 do return

	stack: [128]i32
	sp: i32 = 0
	stack[0] = tree.root
	sp = 1

	worst_d2: f32 = 1e18

	for sp > 0 {
		sp -= 1
		nid := stack[sp]
		node := tree.nodes[nid]
		p := pts[node.pt_idx]
		d := q - p
		d2 := dot3(d, d)

		if d2 < worst_d2 {
			// Insert into bounded sorted K-list
			pos := KNN_K - 1
			for pos > 0 && out_d2[pos - 1] > d2 {
				out_d2[pos] = out_d2[pos - 1]
				out_idx[pos] = out_idx[pos - 1]
				pos -= 1
			}
			out_d2[pos] = d2
			out_idx[pos] = node.pt_idx
			worst_d2 = out_d2[KNN_K - 1]
		}

		diff := q[node.axis] - node.split_val
		near_c := diff <= 0.0 ? node.left : node.right
		far_c := diff <= 0.0 ? node.right : node.left

		if far_c >= 0 && diff * diff < worst_d2 && sp < 127 {
			stack[sp] = far_c
			sp += 1
		}
		if near_c >= 0 && sp < 127 {
			stack[sp] = near_c
			sp += 1
		}
	}
}
