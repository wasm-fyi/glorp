package main

MAX_ERRORS :: 64

DataflowResult :: struct {
	in_states:  [MAX_BLOCKS]AbsState,
	out_states: [MAX_BLOCKS]AbsState,
	rpo:        [MAX_BLOCKS]u8,
	rpo_len:    u8,
	errors:     [MAX_ERRORS]ErrorRecord,
	err_count:  u16,
	iterations: u32,
}

g_dfs_vis: [MAX_BLOCKS]u8
g_postorder: [MAX_BLOCKS]u8
g_post_len: u8

dfs_rpo :: proc "contextless" (fn: ^MirFunc, bb: i8) {
	if bb < 0 || int(bb) >= int(fn.block_count) do return
	idx := int(bb)
	if g_dfs_vis[idx] != 0 do return
	g_dfs_vis[idx] = 1
	b := &fn.blocks[idx]
	if b.term == .Goto {
		dfs_rpo(fn, b.succ0)
	} else if b.term == .Branch {
		dfs_rpo(fn, b.succ0)
		dfs_rpo(fn, b.succ1)
	}
	g_postorder[g_post_len] = u8(idx)
	g_post_len += 1
}

compute_rpo :: proc "contextless" (fn: ^MirFunc, res: ^DataflowResult) {
	for i in 0 ..< MAX_BLOCKS {
		g_dfs_vis[i] = 0
	}
	g_post_len = 0
	dfs_rpo(fn, i8(fn.entry))
	res.rpo_len = g_post_len
	for i in 0 ..< int(g_post_len) {
		res.rpo[i] = g_postorder[int(g_post_len) - 1 - i]
	}
}

record_error :: proc "contextless" (res: ^DataflowResult, bb: u8, st_idx: u8, local: u8, field: u8, kind: MoveErrorKind) {
	if int(res.err_count) >= MAX_ERRORS do return
	// Avoid duplicate error records on same (block, stmt, local, field, kind) across fixpoint iterations
	for i in 0 ..< int(res.err_count) {
		e := &res.errors[i]
		if e.block == bb && e.stmt == st_idx && e.local == local && e.field == field && e.kind == kind {
			return
		}
	}
	res.errors[res.err_count] = ErrorRecord{
		block = bb,
		stmt  = st_idx,
		local = local,
		field = field,
		kind  = kind,
	}
	res.err_count += 1
}

check_place_readable :: proc "contextless" (
	fn: ^MirFunc,
	st: ^AbsState,
	p: Place,
	bb: u8,
	st_idx: u8,
	is_move: bool,
	res: ^DataflowResult,
	record_errs: bool,
) -> bool {
	if int(p.local) >= int(fn.local_count) do return false
	decl := &fn.locals[p.local]
	end := int(p.field_start) + int(p.field_len)
	fc := int(decl.field_count)
	if end > fc do end = fc

	all_ok := true
	has_init := false
	has_moved := false
	for f in int(p.field_start) ..< end {
		fs := get_field(st, p.local, u8(f))
		if fs == .Init {
			has_init = true
			continue
		}
		all_ok = false
		if fs == .Moved {
			has_moved = true
		}
		if record_errs {
			err_kind: MoveErrorKind = .None
			switch fs {
			case .Uninit:
				err_kind = is_move ? .MoveFromUninit : .UseUninit
			case .Moved:
				err_kind = is_move ? .MoveFromMoved : .UseAfterMove
			case .MaybeInit:
				err_kind = is_move ? .MoveFromMaybe : .UseMaybeInit
			case .Init:
			}
			record_error(res, bb, st_idx, p.local, u8(f), err_kind)
		}
	}
	if !all_ok && has_init && has_moved && p.field_len > 1 && record_errs {
		record_error(res, bb, st_idx, p.local, p.field_start, .PartialMoveRead)
	}
	return all_ok
}

apply_stmt :: proc "contextless" (
	fn: ^MirFunc,
	st: ^AbsState,
	stmt: ^Stmt,
	bb: u8,
	st_idx: u8,
	res: ^DataflowResult,
	record_errs: bool,
) {
	switch stmt.kind {
	case .StorageLive:
		if int(stmt.dst.local) < int(fn.local_count) {
			decl := &fn.locals[stmt.dst.local]
			p := Place{local = stmt.dst.local, field_start = 0, field_len = decl.field_count}
			set_place_state(st, p, .Uninit)
		}
	case .StorageDead, .DropLocal:
		if int(stmt.dst.local) < int(fn.local_count) {
			decl := &fn.locals[stmt.dst.local]
			p := Place{local = stmt.dst.local, field_start = 0, field_len = decl.field_count}
			set_place_state(st, p, .Uninit)
		}
	case .AssignInit:
		if int(stmt.dst.local) < int(fn.local_count) {
			set_place_state(st, stmt.dst, .Init)
		}
	case .AssignCopy:
		_ = check_place_readable(fn, st, stmt.src, bb, st_idx, false, res, record_errs)
		if int(stmt.dst.local) < int(fn.local_count) {
			set_place_state(st, stmt.dst, .Init)
		}
	case .MovePlace:
		_ = check_place_readable(fn, st, stmt.src, bb, st_idx, true, res, record_errs)
		if int(stmt.src.local) < int(fn.local_count) {
			src_decl := &fn.locals[stmt.src.local]
			end := int(stmt.src.field_start) + int(stmt.src.field_len)
			if end > int(src_decl.field_count) do end = int(src_decl.field_count)
			for f in int(stmt.src.field_start) ..< end {
				bit := u16(1) << u16(f)
				if (src_decl.copy_mask & bit) == 0 {
					set_field(st, stmt.src.local, u8(f), .Moved)
				}
			}
		}
		if int(stmt.dst.local) < int(fn.local_count) {
			set_place_state(st, stmt.dst, .Init)
		}
	case .ReinitField:
		if int(stmt.dst.local) < int(fn.local_count) {
			set_place_state(st, stmt.dst, .Init)
		}
	case .UsePlace:
		_ = check_place_readable(fn, st, stmt.src, bb, st_idx, false, res, record_errs)
	}
}

run_dataflow :: proc "contextless" (fn: ^MirFunc, res: ^DataflowResult) {
	res.err_count = 0
	res.iterations = 0
	for i in 0 ..< int(fn.block_count) {
		state_clear(&res.in_states[i], fn.local_count)
		state_clear(&res.out_states[i], fn.local_count)
	}
	compute_rpo(fn, res)

	// Entry block starts reachable with all locals Uninit
	res.in_states[fn.entry].reachable = true

	// Kildall worklist / RPO fixpoint iteration
	work: AbsState
	changed := true
	max_iters := int(fn.block_count) * 8 + 8
	for changed && int(res.iterations) < max_iters {
		changed = false
		res.iterations += 1
		for r in 0 ..< int(res.rpo_len) {
			bb := res.rpo[r]
			if !res.in_states[bb].reachable do continue
			state_copy(&work, &res.in_states[bb], fn.local_count)
			b := &fn.blocks[bb]
			for s in 0 ..< int(b.stmt_count) {
				apply_stmt(fn, &work, &b.stmts[s], bb, u8(s), res, false)
			}
			state_copy(&res.out_states[bb], &work, fn.local_count)

			if b.term == .Goto || b.term == .Branch {
				if b.succ0 >= 0 {
					c0, _ := join_state(&res.in_states[b.succ0], &res.out_states[bb], fn.local_count)
					if c0 do changed = true
				}
			}
			if b.term == .Branch {
				if b.succ1 >= 0 {
					c1, _ := join_state(&res.in_states[b.succ1], &res.out_states[bb], fn.local_count)
					if c1 do changed = true
				}
			}
		}
	}

	// Final diagnostic pass with converged states
	for r in 0 ..< int(res.rpo_len) {
		bb := res.rpo[r]
		if !res.in_states[bb].reachable do continue
		state_copy(&work, &res.in_states[bb], fn.local_count)
		b := &fn.blocks[bb]
		for s in 0 ..< int(b.stmt_count) {
			apply_stmt(fn, &work, &b.stmts[s], bb, u8(s), res, true)
		}
	}
}
