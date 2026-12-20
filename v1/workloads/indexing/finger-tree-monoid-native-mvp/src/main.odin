package main

MAX_ELEMS :: 2048

g_ref:  [MAX_ELEMS]NodeId
g_out:  [MAX_ELEMS]NodeId
g_out2: [MAX_ELEMS]NodeId

fnv_mix :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

xorshift32 :: #force_inline proc "contextless" (s: ^u32) -> u32 {
	x := s^
	x ~= x << 13
	x ~= x >> 17
	x ~= x << 5
	s^ = x
	return x
}

@(export)
benchmark :: proc "c" () -> u64 {
	ft_reset()
	hash: u64 = 14695981039346656037
	rng: u32 = 0x91827364

	// 1. Build sequence of 1500 elements alternating push_front and push_back
	tree := g_empty_tree
	ref_lo := MAX_ELEMS / 2
	ref_hi := MAX_ELEMS / 2

	for i in 0 ..< 1400 {
		r := xorshift32(&rng)
		key := 10000 + u32(i * 17) ~ (r & 0x3FF)
		weight := 1 + (r & 63)
		prio := (r >> 8) & 0xFFFF
		nid := alloc_leaf(key, weight, prio)

		if (r & 1) == 0 {
			tree = ft_push_front(tree, nid)
			ref_lo -= 1
			g_ref[ref_lo] = nid
		} else {
			tree = ft_push_back(tree, nid)
			g_ref[ref_hi] = nid
			ref_hi += 1
		}
	}

	expected_len := ref_hi - ref_lo
	if int(m_count(tree_measure(tree))) != expected_len {
		return 0xDEAD0001
	}

	// Verify exact sequence match against reference deque
	pos := 0
	ft_collect(tree, g_out[:], &pos)
	if pos != expected_len {
		return 0xDEAD0002
	}
	for i in 0 ..< expected_len {
		if g_out[i] != g_ref[ref_lo + i] {
			return 0xDEAD0003
		}
	}

	// 2. Pop 200 elements from both ends and verify monoid annotations
	for i in 0 ..< 100 {
		h_node, t1, ok1 := ft_pop_front(tree)
		if !ok1 || h_node != g_ref[ref_lo] {
			return 0xDEAD0004
		}
		ref_lo += 1
		t2, t_node, ok2 := ft_pop_back(t1)
		if !ok2 || t_node != g_ref[ref_hi - 1] {
			return 0xDEAD0005
		}
		ref_hi -= 1
		tree = t2
		hash = fnv_mix(hash, u64(g_nodes[h_node].key) ~ u64(g_nodes[t_node].prio))
		_ = i
	}

	cur_len := ref_hi - ref_lo
	if int(m_count(tree_measure(tree))) != cur_len {
		return 0xDEAD0006
	}

	// 3. Perform 40 monoid splits (by index, by prefix weight, and by max priority) + concat back
	for step in 0 ..< 40 {
		r := xorshift32(&rng)
		m := tree_measure(tree)
		cnt := m_count(m)
		wsum := m_weight(m)
		maxp := m_max_prio(m)

		kind := SplitPredKind(step % 3)
		thresh: u32 = 0
		switch kind {
		case .ByCount:
			thresh = r % cnt
		case .ByWeight:
			thresh = 1 + (r % wsum)
		case .ByPrio:
			thresh = maxp
		}

		l, mid, rt, ok := ft_split(tree, kind, thresh)
		if !ok || mid == 0 {
			return 0xDEAD0007
		}

		// Verify split invariants
		lm := tree_measure(l)
		rm := tree_measure(rt)
		mm := g_nodes[mid].measure
		if m_count(lm) + 1 + m_count(rm) != cnt {
			return 0xDEAD0008
		}
		if m_weight(lm) + m_weight(mm) + m_weight(rm) != wsum {
			return 0xDEAD0009
		}
		if kind == .ByCount && m_count(lm) != thresh {
			return 0xDEAD000A
		}
		if kind == .ByWeight {
			if m_weight(lm) >= thresh || m_weight(lm) + m_weight(mm) < thresh {
				return 0xDEAD000B
			}
		}
		if kind == .ByPrio && g_nodes[mid].prio != maxp {
			return 0xDEAD000C
		}

		hash = fnv_mix(hash, u64(g_nodes[mid].key))
		hash = fnv_mix(hash, u64(m_count(lm)) | (u64(m_weight(lm)) << 32))
		hash = fnv_mix(hash, u64(m_min_key(rm)))

		// Reorder: concat(right, push_front(left, mid)) — rotates sequence around split point!
		tree = ft_concat(rt, ft_push_front(l, mid))
		if m_count(tree_measure(tree)) != cnt || m_weight(tree_measure(tree)) != wsum {
			return 0xDEAD000D
		}
	}

	// 4. Final traversal and drain via pop_front / pop_back
	pos2 := 0
	ft_collect(tree, g_out2[:], &pos2)
	for i in 0 ..< pos2 {
		n := &g_nodes[g_out2[i]]
		hash = fnv_mix(hash, u64(n.key) * 31 + u64(n.weight) * 17 + u64(n.prio))
	}

	// Drain completely to verify Empty transition
	drain := tree
	drained := 0
	for m_count(tree_measure(drain)) > 0 {
		if (drained & 1) == 0 {
			hd, nx, ok := ft_pop_front(drain)
			if !ok do return 0xDEAD000E
			hash = fnv_mix(hash, u64(g_nodes[hd].key))
			drain = nx
		} else {
			nx, tl, ok := ft_pop_back(drain)
			if !ok do return 0xDEAD000F
			hash = fnv_mix(hash, u64(g_nodes[tl].key))
			drain = nx
		}
		drained += 1
	}
	if drained != pos2 || g_trees[drain].kind != .Empty {
		return 0xDEAD0010
	}

	hash = fnv_mix(hash, u64(g_node_len))
	hash = fnv_mix(hash, u64(g_tree_len))
	return hash
}
