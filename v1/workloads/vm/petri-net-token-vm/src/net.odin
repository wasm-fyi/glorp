package main

MAX_PLACES :: 20
MAX_TRANSITIONS :: 28
MAX_COLORS :: 4
MAX_ARCS :: 6

PreArc :: struct {
	place:     u8,
	color:     u8,
	weight:    u16,
	inhibitor: bool,
	any_color: bool,
}

PostArc :: struct {
	place:         u8,
	color_or_off:  u8,
	weight:        u16,
	inherit_color: bool,
}

Transition :: struct {
	priority:   u16,
	pre_count:  u8,
	post_count: u8,
	pre:        [MAX_ARCS]PreArc,
	post:       [MAX_ARCS]PostArc,
}

Marking :: struct {
	tokens: [MAX_PLACES][MAX_COLORS]u16,
}

PetriNet :: struct {
	num_places:      u8,
	num_transitions: u8,
	num_colors:      u8,
	place_cap:       [MAX_PLACES]u16,
	inv_weight:      [MAX_PLACES]i32,
	transitions:     [MAX_TRANSITIONS]Transition,
	marking:         Marking,
	rr_cursor:       u8,
	fired_count:     u32,
}

net_init :: proc "contextless" (net: ^PetriNet, n_places, n_colors: u8) {
	net.num_places = n_places
	net.num_transitions = 0
	net.num_colors = n_colors
	net.rr_cursor = 0
	net.fired_count = 0
	for p in 0 ..< MAX_PLACES {
		net.place_cap[p] = 255
		net.inv_weight[p] = 0
		for c in 0 ..< MAX_COLORS {
			net.marking.tokens[p][c] = 0
		}
	}
}

net_add_transition :: proc "contextless" (net: ^PetriNet, priority: u16) -> u8 {
	idx := net.num_transitions
	net.num_transitions += 1
	net.transitions[idx].priority = priority
	net.transitions[idx].pre_count = 0
	net.transitions[idx].post_count = 0
	return idx
}

net_add_pre :: proc "contextless" (net: ^PetriNet, tid, place, color: u8, weight: u16, inhibitor, any_color: bool) {
	t := &net.transitions[tid]
	i := t.pre_count
	t.pre_count += 1
	t.pre[i] = PreArc{place = place, color = color, weight = weight, inhibitor = inhibitor, any_color = any_color}
}

net_add_post :: proc "contextless" (net: ^PetriNet, tid, place, color_or_off: u8, weight: u16, inherit_color: bool) {
	t := &net.transitions[tid]
	i := t.post_count
	t.post_count += 1
	t.post[i] = PostArc{place = place, color_or_off = color_or_off, weight = weight, inherit_color = inherit_color}
}

place_total_tokens :: proc "contextless" (m: ^Marking, place, n_colors: u8) -> u32 {
	sum: u32 = 0
	for c in 0 ..< int(n_colors) {
		sum += u32(m.tokens[place][c])
	}
	return sum
}

marking_invariant :: proc "contextless" (net: ^PetriNet, m: ^Marking) -> i64 {
	acc: i64 = 0
	for p in 0 ..< int(net.num_places) {
		w := i64(net.inv_weight[p])
		if w != 0 {
			acc += w * i64(place_total_tokens(m, u8(p), net.num_colors))
		}
	}
	return acc
}

is_enabled_on :: proc "contextless" (net: ^PetriNet, m: ^Marking, tid: u8, out_color: ^u8) -> bool {
	t := &net.transitions[tid]
	chosen_color: u8 = 0
	has_chosen := false

	for i in 0 ..< int(t.pre_count) {
		arc := &t.pre[i]
		if arc.inhibitor {
			if arc.any_color {
				if place_total_tokens(m, arc.place, net.num_colors) >= u32(arc.weight) do return false
			} else {
				if m.tokens[arc.place][arc.color] >= arc.weight do return false
			}
			continue
		}

		if arc.any_color {
			found := false
			start_c := int(net.fired_count + u32(i)) % int(net.num_colors)
			for off in 0 ..< int(net.num_colors) {
				c := u8((start_c + off) % int(net.num_colors))
				if !has_chosen || c == chosen_color {
					if m.tokens[arc.place][c] >= arc.weight {
						chosen_color = c
						has_chosen = true
						found = true
						break
					}
				}
			}
			if !found do return false
		} else {
			if m.tokens[arc.place][arc.color] < arc.weight do return false
		}
	}

	// Check place capacity bounds after post-arc deposits
	for i in 0 ..< int(t.post_count) {
		arc := &t.post[i]
		cur := place_total_tokens(m, arc.place, net.num_colors)
		// Subtract any tokens consumed from the same place
		consumed: u32 = 0
		for j in 0 ..< int(t.pre_count) {
			pa := &t.pre[j]
			if !pa.inhibitor && pa.place == arc.place {
				consumed += u32(pa.weight)
			}
		}
		if cur - consumed + u32(arc.weight) > u32(net.place_cap[arc.place]) {
			return false
		}
	}

	if out_color != nil {
		out_color^ = chosen_color
	}
	return true
}

fire_on :: proc "contextless" (net: ^PetriNet, m: ^Marking, tid: u8, chosen_color: u8) {
	t := &net.transitions[tid]
	for i in 0 ..< int(t.pre_count) {
		arc := &t.pre[i]
		if arc.inhibitor do continue
		c := arc.any_color ? chosen_color : arc.color
		m.tokens[arc.place][c] -= arc.weight
	}
	for i in 0 ..< int(t.post_count) {
		arc := &t.post[i]
		c := arc.inherit_color ? u8((int(chosen_color) + int(arc.color_or_off)) % int(net.num_colors)) : arc.color_or_off
		m.tokens[arc.place][c] += arc.weight
	}
}

select_and_fire :: proc "contextless" (net: ^PetriNet) -> (fired: bool, tid_fired: u8) {
	n := int(net.num_transitions)
	if n == 0 do return false, 0

	best_tid: int = -1
	best_prio: u16 = 0
	best_color: u8 = 0

	start := int(net.rr_cursor) % n
	for off in 0 ..< n {
		tid := u8((start + off) % n)
		c: u8 = 0
		if is_enabled_on(net, &net.marking, tid, &c) {
			prio := net.transitions[tid].priority
			if best_tid < 0 || prio > best_prio {
				best_tid = int(tid)
				best_prio = prio
				best_color = c
			}
		}
	}

	if best_tid < 0 do return false, 0

	fire_on(net, &net.marking, u8(best_tid), best_color)
	net.rr_cursor = u8((best_tid + 1) % n)
	net.fired_count += 1
	return true, u8(best_tid)
}
