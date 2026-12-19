package main

mac_search :: proc "contextless" (csp: ^CSP, depth: int, last_var: int, last_val: int) -> bool {
	if csp.timed_out {
		return false
	}
	csp.nodes += 1
	if csp.nodes >= csp.node_limit {
		csp.timed_out = true
		return false
	}

	v := select_var_dom_wdeg(csp)
	if v < 0 {
		return true
	}

	dom_v := csp.dom[v]
	if dom_v == 0 {
		return false
	}

	tmp := dom_v
	for tmp != 0 {
		val := ctz64(tmp)
		tmp &= tmp - 1

		csp.cur_level += 1
		mark := csp.trail_top
		var_stamp := csp.saved_stamp[v]
		// Save old stamp arrays? We simply use monotonically increasing cur_level!
		_ = var_stamp

		csp_save_var(csp, v)
		csp.dom[v] = u64(1) << uint(val)
		csp.assigned[v] = i32(val)

		if ac3_propagate(csp, v) {
			if mac_search(csp, depth + 1, v, val) {
				return true
			}
		} else if last_var >= 0 && depth <= 4 {
			// Record binary conflict nogood: (last_var == last_val) => (v != val)
			csp_add_nogood(csp, last_var, last_val, v, val)
		}

		csp.assigned[v] = -1
		csp_untrail(csp, mark)

		if csp.timed_out {
			return false
		}
	}
	return false
}

mac_solve :: proc "contextless" (csp: ^CSP, node_limit: u64, sol: []i32) -> bool {
	csp.node_limit = node_limit
	if !ac3_propagate(csp, -1) {
		return false
	}
	ok := mac_search(csp, 0, -1, -1)
	if ok {
		for i in 0 ..< csp.n_vars {
			if csp.assigned[i] >= 0 {
				sol[i] = csp.assigned[i]
			} else if csp.dom[i] != 0 {
				sol[i] = i32(ctz64(csp.dom[i]))
			} else {
				sol[i] = -1
			}
		}
	}
	return ok
}
