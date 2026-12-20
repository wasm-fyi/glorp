package main

MAX_VARS    :: 96
MAX_CONSTRS :: 1024
MAX_INC     :: 96
MAX_TRAIL   :: 8192
MAX_NOGOODS :: 256

ConstrKind :: enum u8 {
	NEQ = 0,      // x_u != x_v
	DIAG_NEQ = 1, // |x_u - x_v| != param (N-Queens diagonal)
	ABS_GE = 2,   // |x_u - x_v| >= param (Frequency / T-coloring separation)
	LT = 3,       // x_u < x_v
}

Constraint :: struct {
	u:      i32,
	v:      i32,
	param:  i32,
	kind:   ConstrKind,
	weight: u32,
}

Nogood :: struct {
	var_a: i16,
	val_a: i16,
	var_b: i16,
	val_b: i16,
}

CSP :: struct {
	n_vars:    int,
	n_constrs: int,
	n_nogoods: int,
	dom:       [MAX_VARS]u64,
	assigned:  [MAX_VARS]i32,
	constrs:   [MAX_CONSTRS]Constraint,
	inc:       [MAX_VARS][MAX_INC]i32,
	inc_len:   [MAX_VARS]i32,
	nogoods:   [MAX_NOGOODS]Nogood,

	// Trailing stack for O(1) domain undo
	trail:       [MAX_TRAIL]TrailEntry,
	trail_top:   int,
	saved_stamp: [MAX_VARS]i32,
	cur_level:   i32,

	// AC-3 queue & stats
	queue:       [MAX_CONSTRS * 2]i32,
	in_queue:    [MAX_CONSTRS * 2]bool,
	nodes:       u64,
	wipeouts:    u64,
	pruned_ng:   u64,
	node_limit:  u64,
	timed_out:   bool,
}

csp_init :: proc "contextless" (csp: ^CSP, n_vars: int, dom_size: int) {
	csp.n_vars = n_vars
	csp.n_constrs = 0
	csp.n_nogoods = 0
	csp.trail_top = 0
	csp.cur_level = 1
	csp.nodes = 0
	csp.wipeouts = 0
	csp.pruned_ng = 0
	csp.timed_out = false

	full := dom_range_mask(dom_size)
	for i in 0 ..< n_vars {
		csp.dom[i] = full
		csp.assigned[i] = -1
		csp.inc_len[i] = 0
		csp.saved_stamp[i] = 0
	}
}

csp_add_constr :: proc "contextless" (csp: ^CSP, u, v: int, kind: ConstrKind, param: int = 0) {
	if csp.n_constrs >= MAX_CONSTRS || u == v {
		return
	}
	cid := i32(csp.n_constrs)
	csp.constrs[cid] = Constraint{
		u      = i32(u),
		v      = i32(v),
		param  = i32(param),
		kind   = kind,
		weight = 1,
	}
	csp.n_constrs += 1

	lu := csp.inc_len[u]
	if int(lu) < MAX_INC {
		csp.inc[u][lu] = cid
		csp.inc_len[u] = lu + 1
	}
	lv := csp.inc_len[v]
	if int(lv) < MAX_INC {
		csp.inc[v][lv] = cid
		csp.inc_len[v] = lv + 1
	}
}

csp_save_var :: proc "contextless" (csp: ^CSP, v: int) {
	if csp.saved_stamp[v] != csp.cur_level && csp.trail_top < MAX_TRAIL {
		csp.trail[csp.trail_top] = TrailEntry{
			var_idx = i32(v),
			old_dom = csp.dom[v],
		}
		csp.trail_top += 1
		csp.saved_stamp[v] = csp.cur_level
	}
}

csp_untrail :: proc "contextless" (csp: ^CSP, mark: int) {
	for csp.trail_top > mark {
		csp.trail_top -= 1
		e := csp.trail[csp.trail_top]
		csp.dom[e.var_idx] = e.old_dom
	}
}

csp_add_nogood :: proc "contextless" (csp: ^CSP, va, vala, vb, valb: int) {
	if va == vb || csp.n_nogoods >= MAX_NOGOODS {
		return
	}
	csp.nogoods[csp.n_nogoods] = Nogood{
		var_a = i16(va),
		val_a = i16(vala),
		var_b = i16(vb),
		val_b = i16(valb),
	}
	csp.n_nogoods += 1
}

check_pair :: proc "contextless" (c: ^Constraint, a, b: int, u_is_first: bool) -> bool {
	val_u := u_is_first ? a : b
	val_v := u_is_first ? b : a
	switch c.kind {
	case .NEQ:
		return val_u != val_v
	case .DIAG_NEQ:
		d := val_u - val_v
		if d < 0 { d = -d }
		return d != int(c.param)
	case .ABS_GE:
		d := val_u - val_v
		if d < 0 { d = -d }
		return d >= int(c.param)
	case .LT:
		return val_u < val_v
	}
	return false
}

csp_verify_solution :: proc "contextless" (csp: ^CSP, sol: []i32) -> bool {
	for i in 0 ..< csp.n_vars {
		if sol[i] < 0 {
			return false
		}
	}
	for c_idx in 0 ..< csp.n_constrs {
		c := &csp.constrs[c_idx]
		if !check_pair(c, int(sol[c.u]), int(sol[c.v]), true) {
			return false
		}
	}
	return true
}
