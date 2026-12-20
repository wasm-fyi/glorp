package main

ac3_revise :: proc "contextless" (csp: ^CSP, cid: int, u_is_target: bool) -> (revised: bool, wipeout: bool) {
	c := &csp.constrs[cid]
	xi := int(u_is_target ? c.u : c.v)
	xj := int(u_is_target ? c.v : c.u)

	dj := csp.dom[xj]
	if dj == 0 {
		return false, true
	}

	di := csp.dom[xi]
	new_di := di

	// Fast-path for NEQ when xj is singleton (most frequent case)
	if c.kind == .NEQ {
		if (dj & (dj - 1)) == 0 {
			// xj has single value, forbid it in xi
			new_di = di & ~dj
			if new_di != di {
				csp_save_var(csp, xi)
				csp.dom[xi] = new_di
				if new_di == 0 {
					c.weight += 1
					csp.wipeouts += 1
					return true, true
				}
				return true, false
			}
		}
		return false, false
	}

	tmp_i := di
	for tmp_i != 0 {
		a := ctz64(tmp_i)
		tmp_i &= tmp_i - 1

		// Check if any b in dj supports a
		supported := false
		tmp_j := dj
		for tmp_j != 0 {
			b := ctz64(tmp_j)
			tmp_j &= tmp_j - 1
			if check_pair(c, a, b, u_is_target) {
				supported = true
				break
			}
		}
		if !supported {
			new_di = dom_clear(new_di, a)
		}
	}

	if new_di != di {
		csp_save_var(csp, xi)
		csp.dom[xi] = new_di
		if new_di == 0 {
			c.weight += 1
			csp.wipeouts += 1
			return true, true
		}
		return true, false
	}
	return false, false
}

ac3_propagate :: proc "contextless" (csp: ^CSP, seed_var: int) -> bool {
	cap := MAX_CONSTRS * 2
	for k in 0 ..< csp.n_constrs * 2 {
		csp.in_queue[k] = false
	}
	head := 0
	tail := 0

	enqueue_arc :: proc "contextless" (csp: ^CSP, arc: int, tail: ^int, cap: int) {
		if !csp.in_queue[arc] {
			csp.in_queue[arc] = true
			csp.queue[tail^] = i32(arc)
			tail^ = (tail^ + 1) % cap
		}
	}

	// Apply learned binary nogoods triggered by singleton domains first
	for ng_i in 0 ..< csp.n_nogoods {
		ng := csp.nogoods[ng_i]
		da := csp.dom[ng.var_a]
		db := csp.dom[ng.var_b]
		if da == (u64(1) << uint(ng.val_a)) && dom_test(db, int(ng.val_b)) {
			csp_save_var(csp, int(ng.var_b))
			nb := dom_clear(db, int(ng.val_b))
			csp.dom[ng.var_b] = nb
			csp.pruned_ng += 1
			if nb == 0 {
				csp.wipeouts += 1
				return false
			}
			len_b := int(csp.inc_len[ng.var_b])
			for idx in 0 ..< len_b {
				cid := int(csp.inc[ng.var_b][idx])
				c := &csp.constrs[cid]
				other := int(c.u) == int(ng.var_b) ? int(c.v) : int(c.u)
				arc := cid * 2 + (int(c.u) == other ? 0 : 1)
				enqueue_arc(csp, arc, &tail, cap)
			}
		}
	}

	if seed_var < 0 {
		// Full AC-3 initialization: enqueue all directed arcs
		for cid in 0 ..< csp.n_constrs {
			enqueue_arc(csp, cid * 2, &tail, cap)
			enqueue_arc(csp, cid * 2 + 1, &tail, cap)
		}
	} else {
		// Enqueue arcs pointing into neighbors of seed_var
		len_s := int(csp.inc_len[seed_var])
		for idx in 0 ..< len_s {
			cid := int(csp.inc[seed_var][idx])
			c := &csp.constrs[cid]
			// If c.u == seed_var, revise c.v (dir = 1); else revise c.u (dir = 0)
			dir := int(c.u) == seed_var ? 1 : 0
			enqueue_arc(csp, cid * 2 + dir, &tail, cap)
		}
	}

	for head != tail {
		arc := int(csp.queue[head])
		head = (head + 1) % cap
		csp.in_queue[arc] = false

		cid := arc >> 1
		u_is_target := (arc & 1) == 0
		revised, wipeout := ac3_revise(csp, cid, u_is_target)
		if wipeout {
			return false
		}
		if revised {
			c := &csp.constrs[cid]
			xi := int(u_is_target ? c.u : c.v)
			len_i := int(csp.inc_len[xi])
			for idx in 0 ..< len_i {
				ncid := int(csp.inc[xi][idx])
				if ncid == cid {
					continue
				}
				nc := &csp.constrs[ncid]
				ndir := int(nc.u) == xi ? 1 : 0
				enqueue_arc(csp, ncid * 2 + ndir, &tail, cap)
			}
		}
	}
	return true
}

// Boussemart's dom/wdeg variable selection heuristic:
// chooses unassigned variable minimizing |dom(x)| / wdeg(x).
select_var_dom_wdeg :: proc "contextless" (csp: ^CSP) -> int {
	best_var := -1
	best_dom := 1000000
	best_wdeg := 1

	for v in 0 ..< csp.n_vars {
		if csp.assigned[v] >= 0 {
			continue
		}
		dsize := popcnt64(csp.dom[v])
		if dsize == 0 {
			return v
		}
		if dsize == 1 {
			return v
		}
		wdeg := 1
		len_v := int(csp.inc_len[v])
		for idx in 0 ..< len_v {
			cid := int(csp.inc[v][idx])
			c := &csp.constrs[cid]
			other := int(c.u) == v ? int(c.v) : int(c.u)
			if csp.assigned[other] < 0 {
				wdeg += int(c.weight)
			}
		}
		// Compare dsize / wdeg < best_dom / best_wdeg via integer cross-multiplication
		if best_var < 0 || dsize * best_wdeg < best_dom * wdeg {
			best_var = v
			best_dom = dsize
			best_wdeg = wdeg
		}
	}
	return best_var
}
