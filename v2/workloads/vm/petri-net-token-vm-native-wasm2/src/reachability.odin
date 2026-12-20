package main

STATE_HASH_CAP :: 4096
BFS_QUEUE_CAP :: 2048

ReachNode :: struct {
	marking: Marking,
	depth:   u16,
}

ReachResult :: struct {
	states_explored:  u32,
	edges_traversed:  u32,
	deadlocks:        u32,
	invariant_ok:     bool,
	bounded_ok:       bool,
	target_reached:   bool,
	target_min_depth: u16,
}

ReachWorkspace :: struct {
	hash_used: [STATE_HASH_CAP]bool,
	hash_vals: [STATE_HASH_CAP]u64,
	hash_idx:  [STATE_HASH_CAP]u16,
	queue:     [BFS_QUEUE_CAP]ReachNode,
}

g_reach_ws: ReachWorkspace

hash_marking :: proc "contextless" (m: ^Marking, n_places, n_colors: u8) -> u64 {
	h: u64 = 0xcbf29ce484222325
	for p in 0 ..< int(n_places) {
		for c in 0 ..< int(n_colors) {
			v := u64(m.tokens[p][c])
			h ~= v
			h *= 0x100000001b3
		}
	}
	return h
}

marking_equal :: proc "contextless" (a, b: ^Marking, n_places, n_colors: u8) -> bool {
	for p in 0 ..< int(n_places) {
		for c in 0 ..< int(n_colors) {
			if a.tokens[p][c] != b.tokens[p][c] do return false
		}
	}
	return true
}

insert_state :: proc "contextless" (ws: ^ReachWorkspace, net: ^PetriNet, m: ^Marking, q_len: u16) -> bool {
	h := hash_marking(m, net.num_places, net.num_colors)
	mask := u64(STATE_HASH_CAP - 1)
	slot := int(h & mask)
	for _ in 0 ..< STATE_HASH_CAP {
		if !ws.hash_used[slot] {
			ws.hash_used[slot] = true
			ws.hash_vals[slot] = h
			ws.hash_idx[slot] = q_len
			return true
		}
		if ws.hash_vals[slot] == h {
			existing := &ws.queue[ws.hash_idx[slot]].marking
			if marking_equal(existing, m, net.num_places, net.num_colors) {
				return false
			}
		}
		slot = (slot + 1) & int(mask)
	}
	return false
}

explore_reachability :: proc "contextless" (
	net: ^PetriNet,
	max_states: u16,
	target_place: u8,
	target_min_tokens: u16,
) -> ReachResult {
	ws := &g_reach_ws
	for i in 0 ..< STATE_HASH_CAP {
		ws.hash_used[i] = false
	}

	res := ReachResult {
		invariant_ok = true,
		bounded_ok   = true,
	}

	init_inv := marking_invariant(net, &net.marking)

	ws.queue[0] = ReachNode{marking = net.marking, depth = 0}
	_ = insert_state(ws, net, &net.marking, 0)
	head: u16 = 0
	tail: u16 = 1

	limit := max_states
	if limit > BFS_QUEUE_CAP do limit = BFS_QUEUE_CAP

	for head < tail {
		cur := ws.queue[head]
		head += 1
		res.states_explored += 1

		if marking_invariant(net, &cur.marking) != init_inv {
			res.invariant_ok = false
		}
		for p in 0 ..< int(net.num_places) {
			if place_total_tokens(&cur.marking, u8(p), net.num_colors) > u32(net.place_cap[p]) {
				res.bounded_ok = false
			}
		}
		if target_place < net.num_places {
			if place_total_tokens(&cur.marking, target_place, net.num_colors) >= u32(target_min_tokens) {
				if !res.target_reached {
					res.target_reached = true
					res.target_min_depth = cur.depth
				}
			}
		}

		enabled_any := false
		for tid in 0 ..< int(net.num_transitions) {
			t := &net.transitions[tid]
			// Explore every enabled color binding for any_color transitions
			has_any_color := false
			for i in 0 ..< int(t.pre_count) {
				if t.pre[i].any_color && !t.pre[i].inhibitor {
					has_any_color = true
					break
				}
			}
			color_limit := has_any_color ? int(net.num_colors) : 1
			for c_try in 0 ..< color_limit {
				can_fire := true
				chosen := u8(c_try)
				for i in 0 ..< int(t.pre_count) {
					arc := &t.pre[i]
					if arc.inhibitor {
						if arc.any_color {
							if place_total_tokens(&cur.marking, arc.place, net.num_colors) >= u32(arc.weight) {
								can_fire = false
								break
							}
						} else if cur.marking.tokens[arc.place][arc.color] >= arc.weight {
							can_fire = false
							break
						}
					} else {
						c := arc.any_color ? chosen : arc.color
						if cur.marking.tokens[arc.place][c] < arc.weight {
							can_fire = false
							break
						}
					}
				}
				if !can_fire do continue

				// Check capacity
				cap_ok := true
				for i in 0 ..< int(t.post_count) {
					pa := &t.post[i]
					cur_tok := place_total_tokens(&cur.marking, pa.place, net.num_colors)
					cons: u32 = 0
					for j in 0 ..< int(t.pre_count) {
						pre := &t.pre[j]
						if !pre.inhibitor && pre.place == pa.place do cons += u32(pre.weight)
					}
					if cur_tok - cons + u32(pa.weight) > u32(net.place_cap[pa.place]) {
						cap_ok = false
						break
					}
				}
				if !cap_ok do continue

				enabled_any = true
				res.edges_traversed += 1

				next_m := cur.marking
				fire_on(net, &next_m, u8(tid), chosen)
				if tail < limit {
					if insert_state(ws, net, &next_m, tail) {
						ws.queue[tail] = ReachNode{marking = next_m, depth = cur.depth + 1}
						tail += 1
					}
				}
			}
		}

		if !enabled_any {
			res.deadlocks += 1
		}
	}

	return res
}
