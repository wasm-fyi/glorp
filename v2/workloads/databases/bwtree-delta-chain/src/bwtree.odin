package main

MAX_PATH_DEPTH :: 16

bw_init :: proc "contextless" (t: ^BwTree) {
	t.root_pid = 0
	t.next_pid = 1
	t.node_count = 1
	t.stats = {}
	for i in 0 ..< MAX_PIDS {
		t.pid_table[i] = -1
	}
	t.nodes[0] = Node{
		kind          = .BaseLeaf,
		chain_len     = 0,
		count         = 0,
		next_node     = -1,
		right_sibling = -1,
		split_pid     = -1,
		has_high      = false,
	}
	t.pid_table[0] = 0
}

bw_alloc_node :: proc "contextless" (t: ^BwTree) -> i32 {
	if t.node_count >= MAX_NODES {
		return -1
	}
	idx := t.node_count
	t.node_count += 1
	t.nodes[idx] = Node{
		next_node     = -1,
		right_sibling = -1,
		split_pid     = -1,
	}
	return idx
}

bw_alloc_pid :: proc "contextless" (t: ^BwTree, node_idx: i32) -> i32 {
	if t.next_pid >= MAX_PIDS {
		return -1
	}
	pid := t.next_pid
	t.next_pid += 1
	t.pid_table[pid] = node_idx
	return pid
}

bw_cas_pid :: proc "contextless" (t: ^BwTree, pid: i32, expected_ptr: i32, new_ptr: i32) -> bool {
	if pid < 0 || pid >= MAX_PIDS {
		return false
	}
	if t.pid_table[pid] != expected_ptr {
		return false
	}
	t.pid_table[pid] = new_ptr
	t.stats.cas_ops += 1
	return true
}

// Inner node child resolution across DeltaSplit + DeltaIndexEntry + BaseInner.
bw_resolve_inner_child :: proc "contextless" (t: ^BwTree, start_pid: i32, key: i64) -> (pid: i32, is_leaf: bool) {
	cur_pid := start_pid
	for hop := 0; hop < 32; hop += 1 {
		ptr := t.pid_table[cur_pid]
		n := &t.nodes[ptr]

		// Walk chain newest -> oldest
		best_sep: i64 = min(i64)
		has_best := false
		best_child: i32 = -1
		redirected := false

		cur_ptr := ptr
		for cur_ptr >= 0 {
			cn := &t.nodes[cur_ptr]
			switch cn.kind {
			case .DeltaSplit:
				if key >= cn.key {
					cur_pid = cn.split_pid
					redirected = true
				}
			case .DeltaIndexEntry:
				if key >= cn.key && (!has_best || cn.key > best_sep) {
					has_best = true
					best_sep = cn.key
					best_child = cn.split_pid
				}
			case .BaseInner:
				if cn.has_high && key >= cn.high_key && cn.right_sibling >= 0 {
					cur_pid = cn.right_sibling
					redirected = true
					break
				}
				// Find largest separator <= key in BaseInner
				cnt := int(cn.count)
				idx := 0
				for idx < cnt && cn.keys[idx] <= key {
					idx += 1
				}
				if idx > 0 {
					sep := cn.keys[idx - 1]
					if !has_best || sep > best_sep {
						has_best = true
						best_sep = sep
						best_child = cn.children[idx]
					}
				} else if !has_best {
					best_child = cn.children[0]
				}
			case .BaseLeaf:
				return cur_pid, true
			case .DeltaInsert, .DeltaDelete:
				// Leaf delta chain reached
				return cur_pid, true
			}
			if redirected {
				break
			}
			cur_ptr = cn.next_node
		}

		if redirected {
			continue
		}
		if n.kind == .BaseLeaf {
			return cur_pid, true
		}
		return best_child, false
	}
	return cur_pid, true
}

bw_find_leaf :: proc "contextless" (t: ^BwTree, key: i64, path: ^[MAX_PATH_DEPTH]i32) -> (leaf_pid: i32, depth: int) {
	cur := t.root_pid
	d := 0
	for step := 0; step < MAX_PATH_DEPTH; step += 1 {
		ptr := t.pid_table[cur]
		// Check if this PID is a leaf by walking to base
		base_ptr := ptr
		for base_ptr >= 0 {
			bn := &t.nodes[base_ptr]
			if bn.kind == .BaseLeaf {
				path[d] = cur
				return cur, d
			}
			if bn.kind == .BaseInner {
				break
			}
			base_ptr = bn.next_node
		}
		path[d] = cur
		d += 1
		next_pid, is_leaf := bw_resolve_inner_child(t, cur, key)
		if is_leaf {
			path[d - 1] = next_pid
			return next_pid, d - 1
		}
		cur = next_pid
	}
	return cur, d
}

bw_lookup :: proc "contextless" (t: ^BwTree, key: i64) -> (u64, bool) {
	var_path: [MAX_PATH_DEPTH]i32
	leaf_pid, _ := bw_find_leaf(t, key, &var_path)
	cur_pid := leaf_pid

	for hop := 0; hop < 32; hop += 1 {
		cur_ptr := t.pid_table[cur_pid]
		redirected := false
		for cur_ptr >= 0 {
			cn := &t.nodes[cur_ptr]
			switch cn.kind {
			case .DeltaSplit:
				if key >= cn.key {
					cur_pid = cn.split_pid
					redirected = true
				}
			case .DeltaInsert:
				if cn.key == key {
					return cn.val, true
				}
			case .DeltaDelete:
				if cn.key == key {
					return 0, false
				}
			case .BaseLeaf:
				if cn.has_high && key >= cn.high_key && cn.right_sibling >= 0 {
					cur_pid = cn.right_sibling
					redirected = true
					break
				}
				t.stats.simd_probes += 1
				idx, ok := simd_find_i64(&cn.keys[0], int(cn.count), key)
				if ok {
					return cn.vals[idx], true
				}
				return 0, false
			case .BaseInner, .DeltaIndexEntry:
				return 0, false
			}
			if redirected {
				break
			}
			cur_ptr = cn.next_node
		}
		if !redirected {
			break
		}
	}
	return 0, false
}

// Replays a leaf's delta chain onto its BaseLeaf in chronological order (oldest -> newest).
bw_materialize_leaf :: proc "contextless" (t: ^BwTree, pid: i32, out_keys: ^[MAX_CONSOL]i64, out_vals: ^[MAX_CONSOL]u64) -> (count: int, right_sib: i32, high_key: i64, has_high: bool) {
	chain: [32]i32
	clen := 0
	cur_ptr := t.pid_table[pid]
	base_ptr: i32 = -1

	for cur_ptr >= 0 && clen < 32 {
		cn := &t.nodes[cur_ptr]
		if cn.kind == .BaseLeaf {
			base_ptr = cur_ptr
			break
		}
		chain[clen] = cur_ptr
		clen += 1
		cur_ptr = cn.next_node
	}

	if base_ptr < 0 {
		return 0, -1, 0, false
	}

	base := &t.nodes[base_ptr]
	n := int(base.count)
	for i in 0 ..< n {
		out_keys[i] = base.keys[i]
		out_vals[i] = base.vals[i]
	}
	r_sib := base.right_sibling
	h_key := base.high_key
	h_flag := base.has_high

	// Replay oldest -> newest
	for i := clen - 1; i >= 0; i -= 1 {
		dn := &t.nodes[chain[i]]
		switch dn.kind {
		case .DeltaInsert:
			pos := 0
			for pos < n && out_keys[pos] < dn.key {
				pos += 1
			}
			if pos < n && out_keys[pos] == dn.key {
				out_vals[pos] = dn.val
			} else if n < MAX_CONSOL {
				for j := n; j > pos; j -= 1 {
					out_keys[j] = out_keys[j - 1]
					out_vals[j] = out_vals[j - 1]
				}
				out_keys[pos] = dn.key
				out_vals[pos] = dn.val
				n += 1
			}
		case .DeltaDelete:
			pos := 0
			for pos < n && out_keys[pos] < dn.key {
				pos += 1
			}
			if pos < n && out_keys[pos] == dn.key {
				for j := pos; j + 1 < n; j += 1 {
					out_keys[j] = out_keys[j + 1]
					out_vals[j] = out_vals[j + 1]
				}
				n -= 1
			}
		case .DeltaSplit:
			// Truncate entries >= split_key
			keep := 0
			for keep < n && out_keys[keep] < dn.key {
				keep += 1
			}
			n = keep
			r_sib = dn.split_pid
			h_key = dn.key
			h_flag = true
		case .BaseLeaf, .BaseInner, .DeltaIndexEntry:
		}
	}

	return n, r_sib, h_key, h_flag
}

bw_install_parent_sep :: proc "contextless" (t: ^BwTree, path: ^[MAX_PATH_DEPTH]i32, depth: int, sep_key: i64, left_pid: i32, right_pid: i32) {
	if depth == 0 {
		// Create new root BaseInner
		new_root_node := bw_alloc_node(t)
		if new_root_node < 0 {
			return
		}
		nr := &t.nodes[new_root_node]
		nr.kind = .BaseInner
		nr.count = 1
		nr.keys[0] = sep_key
		nr.children[0] = left_pid
		nr.children[1] = right_pid
		new_root_pid := bw_alloc_pid(t, new_root_node)
		if new_root_pid >= 0 {
			t.root_pid = new_root_pid
		}
		return
	}

	parent_pid := path[depth - 1]
	head_ptr := t.pid_table[parent_pid]
	head_node := &t.nodes[head_ptr]
	if head_node.chain_len + 1 < DELTA_LIMIT {
		d_idx := bw_alloc_node(t)
		if d_idx < 0 {
			return
		}
		t.nodes[d_idx] = Node{
			kind      = .DeltaIndexEntry,
			chain_len = head_node.chain_len + 1,
			next_node = head_ptr,
			split_pid = right_pid,
			key       = sep_key,
		}
		_ = bw_cas_pid(t, parent_pid, head_ptr, d_idx)
		return
	}

	// Consolidate inner parent
	bw_consolidate_inner(t, parent_pid, path, depth - 1, sep_key, right_pid, true)
}

bw_consolidate_inner :: proc "contextless" (t: ^BwTree, pid: i32, path: ^[MAX_PATH_DEPTH]i32, depth: int, extra_sep: i64, extra_right: i32, has_extra: bool) {
	t.stats.consolidations += 1
	chain: [32]i32
	clen := 0
	cur_ptr := t.pid_table[pid]
	base_ptr: i32 = -1
	for cur_ptr >= 0 && clen < 32 {
		cn := &t.nodes[cur_ptr]
		if cn.kind == .BaseInner {
			base_ptr = cur_ptr
			break
		}
		chain[clen] = cur_ptr
		clen += 1
		cur_ptr = cn.next_node
	}
	if base_ptr < 0 {
		return
	}

	base := &t.nodes[base_ptr]
	seps: [MAX_CONSOL]i64
	kids: [MAX_CONSOL + 1]i32
	n := int(base.count)
	for i in 0 ..< n {
		seps[i] = base.keys[i]
		kids[i] = base.children[i]
	}
	kids[n] = base.children[n]
	r_sib := base.right_sibling
	h_key := base.high_key
	h_flag := base.has_high

	insert_sep :: proc "contextless" (seps: ^[MAX_CONSOL]i64, kids: ^[MAX_CONSOL + 1]i32, n: ^int, k: i64, right_c: i32) {
		pos := 0
		for pos < n^ && seps[pos] < k {
			pos += 1
		}
		if pos < n^ && seps[pos] == k {
			kids[pos + 1] = right_c
			return
		}
		if n^ >= MAX_CONSOL {
			return
		}
		for j := n^; j > pos; j -= 1 {
			seps[j] = seps[j - 1]
			kids[j + 1] = kids[j]
		}
		seps[pos] = k
		kids[pos + 1] = right_c
		n^ += 1
	}

	for i := clen - 1; i >= 0; i -= 1 {
		dn := &t.nodes[chain[i]]
		if dn.kind == .DeltaIndexEntry {
			insert_sep(&seps, &kids, &n, dn.key, dn.split_pid)
		} else if dn.kind == .DeltaSplit {
			keep := 0
			for keep < n && seps[keep] < dn.key {
				keep += 1
			}
			n = keep
			r_sib = dn.split_pid
			h_key = dn.key
			h_flag = true
		}
	}
	if has_extra {
		insert_sep(&seps, &kids, &n, extra_sep, extra_right)
	}

	if n <= BASE_CAP {
		nb_idx := bw_alloc_node(t)
		if nb_idx < 0 {
			return
		}
		nb := &t.nodes[nb_idx]
		nb.kind = .BaseInner
		nb.count = u16(n)
		nb.right_sibling = r_sib
		nb.high_key = h_key
		nb.has_high = h_flag
		for i in 0 ..< n {
			nb.keys[i] = seps[i]
			nb.children[i] = kids[i]
		}
		nb.children[n] = kids[n]
		_ = bw_cas_pid(t, pid, t.pid_table[pid], nb_idx)
		return
	}

	// Split inner node
	t.stats.splits += 1
	mid := n / 2
	prom_sep := seps[mid]

	r_idx := bw_alloc_node(t)
	l_idx := bw_alloc_node(t)
	if r_idx < 0 || l_idx < 0 {
		return
	}

	rn := &t.nodes[r_idx]
	rn.kind = .BaseInner
	rn.count = u16(n - mid - 1)
	rn.right_sibling = r_sib
	rn.high_key = h_key
	rn.has_high = h_flag
	for i := mid + 1; i < n; i += 1 {
		rn.keys[i - (mid + 1)] = seps[i]
		rn.children[i - (mid + 1)] = kids[i]
	}
	rn.children[n - mid - 1] = kids[n]

	r_pid := bw_alloc_pid(t, r_idx)
	if r_pid < 0 {
		return
	}

	ln := &t.nodes[l_idx]
	ln.kind = .BaseInner
	ln.count = u16(mid)
	ln.right_sibling = r_pid
	ln.high_key = prom_sep
	ln.has_high = true
	for i in 0 ..< mid {
		ln.keys[i] = seps[i]
		ln.children[i] = kids[i]
	}
	ln.children[mid] = kids[mid]

	_ = bw_cas_pid(t, pid, t.pid_table[pid], l_idx)
	bw_install_parent_sep(t, path, depth, prom_sep, pid, r_pid)
}

bw_consolidate_leaf :: proc "contextless" (t: ^BwTree, pid: i32, path: ^[MAX_PATH_DEPTH]i32, depth: int) {
	t.stats.consolidations += 1
	keys: [MAX_CONSOL]i64
	vals: [MAX_CONSOL]u64
	n, r_sib, h_key, h_flag := bw_materialize_leaf(t, pid, &keys, &vals)

	if n <= BASE_CAP {
		nb_idx := bw_alloc_node(t)
		if nb_idx < 0 {
			return
		}
		nb := &t.nodes[nb_idx]
		nb.kind = .BaseLeaf
		nb.count = u16(n)
		nb.right_sibling = r_sib
		nb.high_key = h_key
		nb.has_high = h_flag
		for i in 0 ..< n {
			nb.keys[i] = keys[i]
			nb.vals[i] = vals[i]
		}
		_ = bw_cas_pid(t, pid, t.pid_table[pid], nb_idx)
		return
	}

	// Bw-Tree 2-phase leaf split
	t.stats.splits += 1
	mid := n / 2
	split_key := keys[mid]

	r_idx := bw_alloc_node(t)
	l_idx := bw_alloc_node(t)
	if r_idx < 0 || l_idx < 0 {
		return
	}

	rn := &t.nodes[r_idx]
	rn.kind = .BaseLeaf
	rn.count = u16(n - mid)
	rn.right_sibling = r_sib
	rn.high_key = h_key
	rn.has_high = h_flag
	for i := mid; i < n; i += 1 {
		rn.keys[i - mid] = keys[i]
		rn.vals[i - mid] = vals[i]
	}

	r_pid := bw_alloc_pid(t, r_idx)
	if r_pid < 0 {
		return
	}

	// First install DeltaSplit onto old chain briefly, then swap consolidated BaseLeaf
	old_head := t.pid_table[pid]
	split_delta := bw_alloc_node(t)
	if split_delta >= 0 {
		t.nodes[split_delta] = Node{
			kind      = .DeltaSplit,
			chain_len = t.nodes[old_head].chain_len + 1,
			next_node = old_head,
			split_pid = r_pid,
			key       = split_key,
		}
		_ = bw_cas_pid(t, pid, old_head, split_delta)
	}

	ln := &t.nodes[l_idx]
	ln.kind = .BaseLeaf
	ln.count = u16(mid)
	ln.right_sibling = r_pid
	ln.high_key = split_key
	ln.has_high = true
	for i in 0 ..< mid {
		ln.keys[i] = keys[i]
		ln.vals[i] = vals[i]
	}
	_ = bw_cas_pid(t, pid, t.pid_table[pid], l_idx)

	bw_install_parent_sep(t, path, depth, split_key, pid, r_pid)
}

bw_insert :: proc "contextless" (t: ^BwTree, key: i64, val: u64) {
	var_path: [MAX_PATH_DEPTH]i32
	leaf_pid, depth := bw_find_leaf(t, key, &var_path)
	// Follow any active split delta horizontally
	for hop := 0; hop < 16; hop += 1 {
		head := t.pid_table[leaf_pid]
		n := &t.nodes[head]
		if n.kind == .DeltaSplit && key >= n.key {
			leaf_pid = n.split_pid
			continue
		}
		if n.has_high && key >= n.high_key && n.right_sibling >= 0 {
			leaf_pid = n.right_sibling
			continue
		}
		break
	}

	head_ptr := t.pid_table[leaf_pid]
	d_idx := bw_alloc_node(t)
	if d_idx < 0 {
		return
	}
	new_len := t.nodes[head_ptr].chain_len + 1
	t.nodes[d_idx] = Node{
		kind      = .DeltaInsert,
		chain_len = new_len,
		next_node = head_ptr,
		key       = key,
		val       = val,
	}
	_ = bw_cas_pid(t, leaf_pid, head_ptr, d_idx)
	t.stats.delta_inserts += 1

	if new_len >= DELTA_LIMIT {
		bw_consolidate_leaf(t, leaf_pid, &var_path, depth)
	}
}

bw_delete :: proc "contextless" (t: ^BwTree, key: i64) {
	var_path: [MAX_PATH_DEPTH]i32
	leaf_pid, depth := bw_find_leaf(t, key, &var_path)
	head_ptr := t.pid_table[leaf_pid]
	d_idx := bw_alloc_node(t)
	if d_idx < 0 {
		return
	}
	new_len := t.nodes[head_ptr].chain_len + 1
	t.nodes[d_idx] = Node{
		kind      = .DeltaDelete,
		chain_len = new_len,
		next_node = head_ptr,
		key       = key,
	}
	_ = bw_cas_pid(t, leaf_pid, head_ptr, d_idx)
	t.stats.delta_deletes += 1

	if new_len >= DELTA_LIMIT {
		bw_consolidate_leaf(t, leaf_pid, &var_path, depth)
	}
}

bw_range_scan :: proc "contextless" (t: ^BwTree, low: i64, high: i64) -> (count: u32, sum: u64, order_ok: bool) {
	var_path: [MAX_PATH_DEPTH]i32
	cur_pid, _ := bw_find_leaf(t, low, &var_path)
	order_ok = true
	prev_key := min(i64)
	has_prev := false

	keys: [MAX_CONSOL]i64
	vals: [MAX_CONSOL]u64

	for step := 0; step < MAX_PIDS && cur_pid >= 0; step += 1 {
		n, r_sib, _, _ := bw_materialize_leaf(t, cur_pid, &keys, &vals)
		for i in 0 ..< n {
			k := keys[i]
			if k < low {
				continue
			}
			if k > high {
				return count, sum, order_ok
			}
			if has_prev && k <= prev_key {
				order_ok = false
				return count, sum, order_ok
			}
			prev_key = k
			has_prev = true
			count += 1
			sum += vals[i]
		}
		cur_pid = r_sib
	}
	return count, sum, order_ok
}
