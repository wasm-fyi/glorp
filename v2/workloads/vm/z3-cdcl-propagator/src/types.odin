package main

MAX_VARS        :: 512
MAX_LITS        :: 65536
MAX_CLAUSES     :: 8192
MAX_WATCH_NODES :: 65536
MAX_IDL_NODES   :: 32
MAX_IDL_EDGES   :: 256

LIT_UNDEF :: i32(-1)
CREF_NONE :: i32(-1)

VAL_UNASSIGNED :: i8(-1)
VAL_FALSE      :: i8(0)
VAL_TRUE       :: i8(1)

ClauseHeader :: struct {
	offset: i32,
	size:   i32,
	lbd:    i16,
	learnt: bool,
	used:   bool,
	dead:   bool,
}

WatchNode :: struct {
	blocker: i32,
	cref:    i32,
	next:    i32,
}

IdlEdge :: struct {
	u:      i16,
	v:      i16,
	weight: i32,
	lit:    i32, // literal whose truth enables x_u - x_v <= weight
	active: bool,
}

SolverStats :: struct {
	decisions:     u64,
	propagations:  u64,
	conflicts:     u64,
	learnt_total:  u64,
	restarts:      u64,
	db_cleanups:   u64,
	theory_checks: u64,
	theory_confls: u64,
	simd_scans:    u64,
}

Solver :: struct {
	num_vars:         i32,
	orig_clauses:     i32,
	num_clauses:      i32,
	lit_pool_len:     i32,
	decision_level:   i32,
	qhead:            i32,
	trail_len:        i32,
	trail_lim_len:    i32,
	ok:               bool,

	// Clause arena
	clauses:          [MAX_CLAUSES]ClauseHeader,
	lit_pool:         [MAX_LITS]i32,

	// Assignment & implication trail
	assigns:          [MAX_VARS]i8,
	saved_phase:      [MAX_VARS]i8,
	level:            [MAX_VARS]i32,
	reason:           [MAX_VARS]i32,
	trail:            [MAX_VARS]i32,
	trail_lim:        [MAX_VARS]i32,
	seen:             [MAX_VARS]bool,

	// 2-watched-literal lists (linked nodes)
	watch_head:       [MAX_VARS * 2]i32,
	watch_nodes:      [MAX_WATCH_NODES]WatchNode,
	watch_pool_len:   i32,
	watch_free:       i32,

	// VSIDS activity + binary max-heap
	activity:         [MAX_VARS]f64,
	var_inc:          f64,
	var_decay:        f64,
	heap:             [MAX_VARS]i32,
	heap_pos:         [MAX_VARS]i32,
	heap_len:         i32,

	// Conflict analysis & LBD buffers
	learnt_buf:       [MAX_VARS]i32,
	learnt_len:       i32,
	lbd_marks:        [MAX_VARS]u32,
	lbd_stamp:        u32,

	// Glucose-style LBD EMA & Luby restart control
	lbd_ema_fast:     f64,
	lbd_ema_slow:     f64,
	luby_index:       u32,
	next_reduce_lim:  u64,

	// Difference-logic (QF_IDL) theory propagator
	has_theory:       bool,
	idl_nodes:        i32,
	idl_edges_len:    i32,
	idl_edges:        [MAX_IDL_EDGES]IdlEdge,
	var_to_edge:      [MAX_VARS]i32, // -1 if purely boolean

	stats:            SolverStats,
}

mk_lit :: #force_inline proc "contextless" (v: i32, sign: i32) -> i32 {
	return (v << 1) | (sign & 1)
}

lit_var :: #force_inline proc "contextless" (l: i32) -> i32 {
	return l >> 1
}

lit_sign :: #force_inline proc "contextless" (l: i32) -> i32 {
	return l & 1
}

lit_neg :: #force_inline proc "contextless" (l: i32) -> i32 {
	return l ~ 1
}

lit_val :: #force_inline proc "contextless" (s: ^Solver, l: i32) -> i8 {
	a := s.assigns[l >> 1]
	if a < 0 {
		return VAL_UNASSIGNED
	}
	return a ~ i8(l & 1)
}
