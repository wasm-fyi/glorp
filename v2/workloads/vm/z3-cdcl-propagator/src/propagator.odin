package main

alloc_watch_node :: proc "contextless" (s: ^Solver) -> i32 {
	if s.watch_free >= 0 {
		idx := s.watch_free
		s.watch_free = s.watch_nodes[idx].next
		return idx
	}
	if s.watch_pool_len >= MAX_WATCH_NODES {
		return -1
	}
	idx := s.watch_pool_len
	s.watch_pool_len += 1
	return idx
}

free_watch_node :: proc "contextless" (s: ^Solver, idx: i32) {
	s.watch_nodes[idx].next = s.watch_free
	s.watch_free = idx
}

add_watch :: proc "contextless" (s: ^Solver, watch_lit: i32, blocker: i32, cref: i32) {
	idx := alloc_watch_node(s)
	if idx < 0 {
		s.ok = false
		return
	}
	s.watch_nodes[idx] = WatchNode{
		blocker = blocker,
		cref    = cref,
		next    = s.watch_head[watch_lit],
	}
	s.watch_head[watch_lit] = idx
}

remove_watch :: proc "contextless" (s: ^Solver, watch_lit: i32, cref: i32) {
	prev: i32 = -1
	curr := s.watch_head[watch_lit]
	for curr >= 0 {
		nxt := s.watch_nodes[curr].next
		if s.watch_nodes[curr].cref == cref {
			if prev < 0 {
				s.watch_head[watch_lit] = nxt
			} else {
				s.watch_nodes[prev].next = nxt
			}
			free_watch_node(s, curr)
			return
		}
		prev = curr
		curr = nxt
	}
}

attach_clause :: proc "contextless" (s: ^Solver, cref: i32) {
	c := &s.clauses[cref]
	l0 := s.lit_pool[c.offset]
	l1 := s.lit_pool[c.offset + 1]
	add_watch(s, l0, l1, cref)
	add_watch(s, l1, l0, cref)
}

detach_clause :: proc "contextless" (s: ^Solver, cref: i32) {
	c := &s.clauses[cref]
	l0 := s.lit_pool[c.offset]
	l1 := s.lit_pool[c.offset + 1]
	remove_watch(s, l0, cref)
	remove_watch(s, l1, cref)
	c.dead = true
}

// --- VSIDS Binary Max-Heap ---

heap_swap :: #force_inline proc "contextless" (s: ^Solver, i, j: i32) {
	vi := s.heap[i]
	vj := s.heap[j]
	s.heap[i] = vj
	s.heap[j] = vi
	s.heap_pos[vj] = i
	s.heap_pos[vi] = j
}

heap_percolate_up :: proc "contextless" (s: ^Solver, i_in: i32) {
	i := i_in
	v := s.heap[i]
	act := s.activity[v]
	for i > 0 {
		p := (i - 1) >> 1
		pv := s.heap[p]
		if act <= s.activity[pv] {
			break
		}
		s.heap[i] = pv
		s.heap_pos[pv] = i
		i = p
	}
	s.heap[i] = v
	s.heap_pos[v] = i
}

heap_percolate_down :: proc "contextless" (s: ^Solver, i_in: i32) {
	i := i_in
	v := s.heap[i]
	act := s.activity[v]
	n := s.heap_len
	for {
		left := (i << 1) + 1
		if left >= n {
			break
		}
		right := left + 1
		child := left
		if right < n && s.activity[s.heap[right]] > s.activity[s.heap[left]] {
			child = right
		}
		cv := s.heap[child]
		if s.activity[cv] <= act {
			break
		}
		s.heap[i] = cv
		s.heap_pos[cv] = i
		i = child
	}
	s.heap[i] = v
	s.heap_pos[v] = i
}

heap_insert :: proc "contextless" (s: ^Solver, v: i32) {
	if s.heap_pos[v] >= 0 {
		return
	}
	idx := s.heap_len
	s.heap_len += 1
	s.heap[idx] = v
	s.heap_pos[v] = idx
	heap_percolate_up(s, idx)
}

heap_pop_max :: proc "contextless" (s: ^Solver) -> i32 {
	if s.heap_len == 0 {
		return -1
	}
	top := s.heap[0]
	s.heap_pos[top] = -1
	s.heap_len -= 1
	if s.heap_len > 0 {
		s.heap[0] = s.heap[s.heap_len]
		s.heap_pos[s.heap[0]] = 0
		heap_percolate_down(s, 0)
	}
	return top
}

var_bump_activity :: proc "contextless" (s: ^Solver, v: i32) {
	s.activity[v] += s.var_inc
	if s.activity[v] > 1e100 {
		_ = simd_rescale_and_quantize_vsids(s)
	}
	if s.heap_pos[v] >= 0 {
		heap_percolate_up(s, s.heap_pos[v])
	}
}

// --- Trail & Propagation ---

unchecked_enqueue :: proc "contextless" (s: ^Solver, p: i32, from_cref: i32) {
	v := lit_var(p)
	s.assigns[v] = i8(1 - lit_sign(p))
	s.level[v] = s.decision_level
	s.reason[v] = from_cref
	s.trail[s.trail_len] = p
	s.trail_len += 1
}

new_decision_level :: proc "contextless" (s: ^Solver) {
	s.trail_lim[s.trail_lim_len] = s.trail_len
	s.trail_lim_len += 1
	s.decision_level += 1
}

cancel_until :: proc "contextless" (s: ^Solver, level: i32) {
	if s.decision_level <= level {
		return
	}
	target := s.trail_lim[level]
	for c := s.trail_len - 1; c >= target; c -= 1 {
		p := s.trail[c]
		v := lit_var(p)
		s.saved_phase[v] = s.assigns[v]
		s.assigns[v] = VAL_UNASSIGNED
		s.reason[v] = CREF_NONE
		heap_insert(s, v)
	}
	s.qhead = target
	s.trail_len = target
	s.trail_lim_len = level
	s.decision_level = level
}

// 2-watched-literal unit propagation (BCP). Returns CREF_NONE if consistent, else conflict cref.
propagate :: proc "contextless" (s: ^Solver) -> i32 {
	for s.qhead < s.trail_len {
		p := s.trail[s.qhead]
		s.qhead += 1
		s.stats.propagations += 1

		false_lit := lit_neg(p)
		curr := s.watch_head[false_lit]
		s.watch_head[false_lit] = -1

		kept_head: i32 = -1
		kept_tail: i32 = -1

		for curr >= 0 {
			nxt := s.watch_nodes[curr].next
			blocker := s.watch_nodes[curr].blocker
			cref := s.watch_nodes[curr].cref

			if lit_val(s, blocker) == VAL_TRUE {
				s.watch_nodes[curr].next = -1
				if kept_tail >= 0 {
					s.watch_nodes[kept_tail].next = curr
				} else {
					kept_head = curr
				}
				kept_tail = curr
				curr = nxt
				continue
			}

			c := &s.clauses[cref]
			lits := s.lit_pool[c.offset : c.offset + c.size]
			if lits[0] == false_lit {
				lits[0], lits[1] = lits[1], lits[0]
			}
			first := lits[0]

			if first != blocker && lit_val(s, first) == VAL_TRUE {
				s.watch_nodes[curr].blocker = first
				s.watch_nodes[curr].next = -1
				if kept_tail >= 0 {
					s.watch_nodes[kept_tail].next = curr
				} else {
					kept_head = curr
				}
				kept_tail = curr
				curr = nxt
				continue
			}

			rep: i32 = -1
			if c.size >= 6 {
				rep = simd_find_replacement_lit(s, lits)
			} else {
				for k: i32 = 2; k < c.size; k += 1 {
					if lit_val(s, lits[k]) != VAL_FALSE {
						rep = k
						break
					}
				}
			}

			if rep >= 2 {
				lits[1], lits[rep] = lits[rep], lits[1]
				new_wl := lits[1]
				s.watch_nodes[curr].blocker = first
				if new_wl == false_lit {
					s.watch_nodes[curr].next = -1
					if kept_tail >= 0 {
						s.watch_nodes[kept_tail].next = curr
					} else {
						kept_head = curr
					}
					kept_tail = curr
				} else {
					s.watch_nodes[curr].next = s.watch_head[new_wl]
					s.watch_head[new_wl] = curr
				}
				curr = nxt
				continue
			}

			// No replacement literal: keep watch on false_lit
			s.watch_nodes[curr].blocker = first
			s.watch_nodes[curr].next = -1
			if kept_tail >= 0 {
				s.watch_nodes[kept_tail].next = curr
			} else {
				kept_head = curr
			}
			kept_tail = curr

			if lit_val(s, first) == VAL_FALSE {
				// Conflict! Splice remaining watches and return cref
				if nxt >= 0 {
					s.watch_nodes[kept_tail].next = nxt
				}
				s.watch_head[false_lit] = kept_head
				s.qhead = s.trail_len
				return cref
			} else {
				unchecked_enqueue(s, first, cref)
			}

			curr = nxt
		}

		s.watch_head[false_lit] = kept_head
	}

	return CREF_NONE
}
