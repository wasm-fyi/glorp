package main

MAX_LEVEL :: 16
MAX_NODES :: 4096
HEAD_IDX  :: 0

SkipNode :: struct {
	key:     i64,
	val:     u64,
	level:   u8,
	forward: [MAX_LEVEL]u32,
}

SkipList :: struct {
	nodes:       [MAX_NODES]SkipNode,
	free_stack:  [MAX_NODES]u32,
	free_top:    u32,
	alloc_cur:   u32,
	cur_level:   u8,
	count:       u32,
	rng_state:   u64,
	cold_steps:  u64,
	finger_steps: u64,
}

sl_splitmix64 :: #force_inline proc "contextless" (s: ^u64) -> u64 {
	s^ += 0x9e3779b97f4a7c15
	z := s^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

sl_init :: proc "contextless" (sl: ^SkipList, seed: u64) {
	sl.free_top = 0
	sl.alloc_cur = 1
	sl.cur_level = 1
	sl.count = 0
	sl.rng_state = seed != 0 ? seed : 0x517cc1b727220a95
	sl.cold_steps = 0
	sl.finger_steps = 0

	sl.nodes[HEAD_IDX].key = -0x7FFFFFFFFFFFFFFF
	sl.nodes[HEAD_IDX].val = 0
	sl.nodes[HEAD_IDX].level = MAX_LEVEL
	for i in 0 ..< MAX_LEVEL {
		sl.nodes[HEAD_IDX].forward[i] = 0
	}
}

sl_random_level :: proc "contextless" (sl: ^SkipList) -> u8 {
	lvl: u8 = 1
	r := sl_splitmix64(&sl.rng_state)
	// Geometric distribution with p = 0.25 (2 bits per level)
	for lvl < MAX_LEVEL && (r & 3) == 0 {
		lvl += 1
		r >>= 2
		if lvl == 16 {
			break
		}
	}
	return lvl
}

sl_alloc_node :: proc "contextless" (sl: ^SkipList, key: i64, val: u64, lvl: u8) -> u32 {
	idx: u32 = 0
	if sl.free_top > 0 {
		sl.free_top -= 1
		idx = sl.free_stack[sl.free_top]
	} else if sl.alloc_cur < MAX_NODES {
		idx = sl.alloc_cur
		sl.alloc_cur += 1
	} else {
		return 0
	}
	sl.nodes[idx].key = key
	sl.nodes[idx].val = val
	sl.nodes[idx].level = lvl
	for i in 0 ..< MAX_LEVEL {
		sl.nodes[idx].forward[i] = 0
	}
	return idx
}

sl_free_node :: proc "contextless" (sl: ^SkipList, idx: u32) {
	if idx != HEAD_IDX && sl.free_top < MAX_NODES {
		sl.free_stack[sl.free_top] = idx
		sl.free_top += 1
	}
}

sl_insert_cold :: proc "contextless" (sl: ^SkipList, key: i64, val: u64) -> bool {
	update: [MAX_LEVEL]u32
	cur: u32 = HEAD_IDX
	for lvl := int(sl.cur_level) - 1; lvl >= 0; lvl -= 1 {
		for {
			nxt := sl.nodes[cur].forward[lvl]
			if nxt == 0 || sl.nodes[nxt].key >= key {
				break
			}
			cur = nxt
			sl.cold_steps += 1
		}
		update[lvl] = cur
	}

	cand := sl.nodes[cur].forward[0]
	if cand != 0 && sl.nodes[cand].key == key {
		sl.nodes[cand].val = val
		return true
	}

	new_lvl := sl_random_level(sl)
	if new_lvl > sl.cur_level {
		for lvl := int(sl.cur_level); lvl < int(new_lvl); lvl += 1 {
			update[lvl] = HEAD_IDX
		}
		sl.cur_level = new_lvl
	}

	n_idx := sl_alloc_node(sl, key, val, new_lvl)
	if n_idx == 0 {
		return false
	}

	for lvl in 0 ..< int(new_lvl) {
		sl.nodes[n_idx].forward[lvl] = sl.nodes[update[lvl]].forward[lvl]
		sl.nodes[update[lvl]].forward[lvl] = n_idx
	}
	sl.count += 1
	return true
}

sl_find_cold :: proc "contextless" (sl: ^SkipList, key: i64) -> (u64, bool) {
	cur: u32 = HEAD_IDX
	for lvl := int(sl.cur_level) - 1; lvl >= 0; lvl -= 1 {
		for {
			nxt := sl.nodes[cur].forward[lvl]
			if nxt == 0 || sl.nodes[nxt].key >= key {
				break
			}
			cur = nxt
			sl.cold_steps += 1
		}
	}
	cand := sl.nodes[cur].forward[0]
	if cand != 0 && sl.nodes[cand].key == key {
		return sl.nodes[cand].val, true
	}
	return 0, false
}

sl_verify :: proc "contextless" (sl: ^SkipList) -> bool {
	// Verify level 0 strictly increasing and count exact
	seen: u32 = 0
	prev_key: i64 = -0x7FFFFFFFFFFFFFFF
	has_prev := false
	cur := sl.nodes[HEAD_IDX].forward[0]
	for cur != 0 {
		if seen >= MAX_NODES {
			return false
		}
		k := sl.nodes[cur].key
		if has_prev && k <= prev_key {
			return false
		}
		prev_key = k
		has_prev = true
		seen += 1
		cur = sl.nodes[cur].forward[0]
	}
	if seen != sl.count {
		return false
	}

	// Verify each upper level is strictly increasing and every node on level L has node.level >= L+1
	for lvl in 1 ..< int(sl.cur_level) {
		upper_prev: i64 = -0x7FFFFFFFFFFFFFFF
		upper_has := false
		ucur := sl.nodes[HEAD_IDX].forward[lvl]
		steps: u32 = 0
		for ucur != 0 {
			steps += 1
			if steps > sl.count || int(sl.nodes[ucur].level) <= lvl {
				return false
			}
			uk := sl.nodes[ucur].key
			if upper_has && uk <= upper_prev {
				return false
			}
			upper_prev = uk
			upper_has = true
			// Confirm ucur is reachable on level lvl - 1
			found := false
			lcur := sl.nodes[HEAD_IDX].forward[lvl - 1]
			for lcur != 0 {
				if lcur == ucur {
					found = true
					break
				}
				if sl.nodes[lcur].key > uk {
					break
				}
				lcur = sl.nodes[lcur].forward[lvl - 1]
			}
			if !found {
				return false
			}
			ucur = sl.nodes[ucur].forward[lvl]
		}
	}
	return true
}
