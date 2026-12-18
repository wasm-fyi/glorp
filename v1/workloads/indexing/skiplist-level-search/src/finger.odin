package main

SearchFinger :: struct {
	update: [MAX_LEVEL]u32,
	valid:  bool,
}

finger_reset :: proc "contextless" (f: ^SearchFinger) {
	for i in 0 ..< MAX_LEVEL {
		f.update[i] = HEAD_IDX
	}
	f.valid = true
}

// Finger-accelerated search: locates `update[0..cur_level-1]` such that
// update[0] is the predecessor of `key` (strictly < key), reusing finger if possible.
finger_search_update :: proc "contextless" (sl: ^SkipList, f: ^SearchFinger, key: i64, update: ^[MAX_LEVEL]u32) {
	if !f.valid {
		finger_reset(f)
	}

	cur_lvl := int(sl.cur_level)
	start_lvl := cur_lvl - 1
	cur: u32 = HEAD_IDX

	// Fast finger start: if finger[0] is strictly before key, climb up until forward[lvl] >= key
	f0 := f.update[0]
	if f0 != HEAD_IDX && sl.nodes[f0].key < key {
		// Check if f0's next is already >= key -> O(1) immediate hit!
		nxt0 := sl.nodes[f0].forward[0]
		if nxt0 == 0 || sl.nodes[nxt0].key >= key {
			for lvl in 0 ..< cur_lvl {
				// Ensure finger[lvl] is consistent (not past key)
				if f.update[lvl] != HEAD_IDX && sl.nodes[f.update[lvl]].key >= key {
					// Fall back to climbing below
					break
				}
				update[lvl] = f.update[lvl]
			}
			// Verify update[cur_lvl-1] validity or finish normally
			if update[0] == f0 && (cur_lvl == 1 || sl.nodes[update[cur_lvl - 1]].key < key) {
				// Advance each level carefully only if needed; check top level
				top_ok := true
				for lvl in 0 ..< cur_lvl {
					u := f.update[lvl]
					if u != HEAD_IDX && sl.nodes[u].key >= key {
						top_ok = false
						break
					}
					fn := sl.nodes[u].forward[lvl]
					if fn != 0 && sl.nodes[fn].key < key {
						top_ok = false
						break
					}
					update[lvl] = u
				}
				if top_ok {
					sl.finger_steps += 1
					return
				}
			}
		}

		// Climb up from level 0 along the finger to find the lowest level whose forward[lvl] >= key
		lvl := 0
		for lvl < cur_lvl - 1 {
			u := f.update[lvl + 1]
			if u != HEAD_IDX && sl.nodes[u].key >= key {
				break
			}
			nxt := sl.nodes[u].forward[lvl + 1]
			if nxt == 0 || sl.nodes[nxt].key >= key {
				// We found a bracket at lvl + 1, start descending from lvl + 1
				cur = u
				start_lvl = lvl + 1
				// Copy higher finger entries above start_lvl if they also bracket key
				for hi := start_lvl + 1; hi < cur_lvl; hi += 1 {
					update[hi] = f.update[hi]
				}
				break
			}
			lvl += 1
			sl.finger_steps += 1
		}
		if lvl == cur_lvl - 1 {
			u := f.update[cur_lvl - 1]
			if u == HEAD_IDX || sl.nodes[u].key < key {
				cur = u
				start_lvl = cur_lvl - 1
			} else {
				cur = HEAD_IDX
				start_lvl = cur_lvl - 1
			}
		}
	} else {
		// Key <= finger[0], start from HEAD
		cur = HEAD_IDX
		start_lvl = cur_lvl - 1
	}

	for l := start_lvl; l >= 0; l -= 1 {
		for {
			nxt := sl.nodes[cur].forward[l]
			if nxt == 0 || sl.nodes[nxt].key >= key {
				break
			}
			cur = nxt
			sl.finger_steps += 1
		}
		update[l] = cur
	}
}

sl_insert_finger :: proc "contextless" (sl: ^SkipList, f: ^SearchFinger, key: i64, val: u64) -> bool {
	update: [MAX_LEVEL]u32
	finger_search_update(sl, f, key, &update)

	cand := sl.nodes[update[0]].forward[0]
	if cand != 0 && sl.nodes[cand].key == key {
		sl.nodes[cand].val = val
		for l in 0 ..< int(sl.cur_level) {
			f.update[l] = update[l]
		}
		f.valid = true
		return true
	}

	new_lvl := sl_random_level(sl)
	if new_lvl > sl.cur_level {
		for l := int(sl.cur_level); l < int(new_lvl); l += 1 {
			update[l] = HEAD_IDX
		}
		sl.cur_level = new_lvl
	}

	n_idx := sl_alloc_node(sl, key, val, new_lvl)
	if n_idx == 0 {
		return false
	}

	for l in 0 ..< int(new_lvl) {
		sl.nodes[n_idx].forward[l] = sl.nodes[update[l]].forward[l]
		sl.nodes[update[l]].forward[l] = n_idx
	}
	sl.count += 1

	// Advance finger to point through newly inserted node for sequential insert speedup
	for l in 0 ..< int(sl.cur_level) {
		if l < int(new_lvl) {
			f.update[l] = n_idx
		} else {
			f.update[l] = update[l]
		}
	}
	f.valid = true
	return true
}

sl_find_finger :: proc "contextless" (sl: ^SkipList, f: ^SearchFinger, key: i64) -> (u64, bool) {
	update: [MAX_LEVEL]u32
	finger_search_update(sl, f, key, &update)
	for l in 0 ..< int(sl.cur_level) {
		f.update[l] = update[l]
	}
	f.valid = true

	cand := sl.nodes[update[0]].forward[0]
	if cand != 0 && sl.nodes[cand].key == key {
		return sl.nodes[cand].val, true
	}
	return 0, false
}

sl_delete_finger :: proc "contextless" (sl: ^SkipList, f: ^SearchFinger, key: i64) -> bool {
	update: [MAX_LEVEL]u32
	finger_search_update(sl, f, key, &update)

	target := sl.nodes[update[0]].forward[0]
	if target == 0 || sl.nodes[target].key != key {
		return false
	}

	t_lvl := int(sl.nodes[target].level)
	for l in 0 ..< int(sl.cur_level) {
		if l >= t_lvl {
			break
		}
		if sl.nodes[update[l]].forward[l] == target {
			sl.nodes[update[l]].forward[l] = sl.nodes[target].forward[l]
		}
	}

	// Keep finger valid by replacing any pointer to `target` with `update[l]`
	for l in 0 ..< int(sl.cur_level) {
		if f.update[l] == target {
			f.update[l] = update[l]
		} else {
			f.update[l] = update[l]
		}
	}
	f.valid = true

	for sl.cur_level > 1 && sl.nodes[HEAD_IDX].forward[int(sl.cur_level) - 1] == 0 {
		sl.cur_level -= 1
	}

	sl_free_node(sl, target)
	sl.count -= 1
	return true
}

sl_range_scan :: proc "contextless" (
	sl: ^SkipList,
	f: ^SearchFinger,
	lo: i64,
	hi: i64,
	out_keys: []i64,
	out_vals: []u64,
) -> u32 {
	if lo > hi || len(out_keys) == 0 {
		return 0
	}
	update: [MAX_LEVEL]u32
	finger_search_update(sl, f, lo, &update)

	cur := sl.nodes[update[0]].forward[0]
	cnt: u32 = 0
	cap := u32(len(out_keys))
	for cur != 0 && sl.nodes[cur].key <= hi {
		if cnt < cap {
			out_keys[cnt] = sl.nodes[cur].key
			out_vals[cnt] = sl.nodes[cur].val
			cnt += 1
		}
		cur = sl.nodes[cur].forward[0]
	}
	return cnt
}
