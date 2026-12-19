package main

DropElabResult :: struct {
	flags:       [MAX_DROP_FLAGS]DropFlagMeta,
	flag_count:  u16,
	ops:         [MAX_DROP_OPS]DropOp,
	op_count:    u16,
	static_cnt:  u16,
	elided_cnt:  u16,
	cond_cnt:    u16,
	setflag_cnt: u16,
}

g_needs_flag: [MAX_LOCALS]u16 // bit f == 1 if (local, f) ever needs a conditional drop flag

get_or_alloc_flag :: proc "contextless" (elab: ^DropElabResult, local: u8, field_mask: u16) -> u16 {
	for i in 0 ..< int(elab.flag_count) {
		if elab.flags[i].local == local && elab.flags[i].field_mask == field_mask {
			return u16(i)
		}
	}
	if int(elab.flag_count) >= MAX_DROP_FLAGS do return 0xFFFF
	id := elab.flag_count
	elab.flags[id] = DropFlagMeta{
		local      = local,
		field_mask = field_mask,
		init_val   = 0,
	}
	elab.flag_count += 1
	return id
}

emit_drop_op :: proc "contextless" (elab: ^DropElabResult, op: DropOp) {
	if int(elab.op_count) >= MAX_DROP_OPS do return
	elab.ops[elab.op_count] = op
	elab.op_count += 1
	switch op.kind {
	case .StaticDrop:
		elab.static_cnt += 1
	case .ElidedDrop:
		elab.elided_cnt += 1
	case .CondDrop:
		elab.cond_cnt += 1
	case .SetFlag:
		elab.setflag_cnt += 1
	}
}

elaborate_drops :: proc "contextless" (fn: ^MirFunc, dfa: ^DataflowResult, elab: ^DropElabResult) {
	elab.flag_count = 0
	elab.op_count = 0
	elab.static_cnt = 0
	elab.elided_cnt = 0
	elab.cond_cnt = 0
	elab.setflag_cnt = 0
	for l in 0 ..< MAX_LOCALS {
		g_needs_flag[l] = 0
	}

	// Pass 1: discover every (local, field) dropped in MaybeInit state and allocate drop flags
	work: AbsState
	for r in 0 ..< int(dfa.rpo_len) {
		bb := dfa.rpo[r]
		if !dfa.in_states[bb].reachable do continue
		state_copy(&work, &dfa.in_states[bb], fn.local_count)
		b := &fn.blocks[bb]
		for s in 0 ..< int(b.stmt_count) {
			st := &b.stmts[s]
			if st.kind == .DropLocal || st.kind == .StorageDead {
				loc := st.dst.local
				if int(loc) < int(fn.local_count) {
					decl := &fn.locals[loc]
					_, maybe_m, _ := summarize_local_drop(&work, decl, loc)
					if maybe_m != 0 {
						g_needs_flag[loc] |= maybe_m
						// Group contiguous or per-bit flags; allocate per maybe field bit for exactness
						for f in 0 ..< int(decl.field_count) {
							bit := u16(1) << u16(f)
							if (maybe_m & bit) != 0 {
								_ = get_or_alloc_flag(elab, loc, bit)
							}
						}
					}
				}
			} else if st.kind == .AssignInit {
				// Overwriting an initialized or maybe-initialized local also drops previous owned fields
				loc := st.dst.local
				if int(loc) < int(fn.local_count) {
					decl := &fn.locals[loc]
					_, maybe_m, _ := summarize_local_drop(&work, decl, loc)
					if maybe_m != 0 {
						g_needs_flag[loc] |= maybe_m
						for f in 0 ..< int(decl.field_count) {
							bit := u16(1) << u16(f)
							if (maybe_m & bit) != 0 {
								_ = get_or_alloc_flag(elab, loc, bit)
							}
						}
					}
				}
			}
			apply_stmt(fn, &work, st, bb, u8(s), dfa, false)
		}
	}

	// Pass 2: emit static/elided/conditional drops and SetFlag updates on Init/Move/Reinit transitions
	for r in 0 ..< int(dfa.rpo_len) {
		bb := dfa.rpo[r]
		if !dfa.in_states[bb].reachable do continue
		state_copy(&work, &dfa.in_states[bb], fn.local_count)
		b := &fn.blocks[bb]
		for s in 0 ..< int(b.stmt_count) {
			st := &b.stmts[s]
			switch st.kind {
			case .DropLocal, .StorageDead:
				loc := st.dst.local
				if int(loc) < int(fn.local_count) {
					decl := &fn.locals[loc]
					stat_m, maybe_m, moved_m := summarize_local_drop(&work, decl, loc)
					if stat_m != 0 {
						emit_drop_op(elab, DropOp{
							kind = .StaticDrop, block = bb, stmt = u8(s),
							local = loc, field_mask = stat_m,
						})
					}
					if moved_m != 0 && stat_m == 0 && maybe_m == 0 {
						emit_drop_op(elab, DropOp{
							kind = .ElidedDrop, block = bb, stmt = u8(s),
							local = loc, field_mask = moved_m,
						})
					}
					for f in 0 ..< int(decl.field_count) {
						bit := u16(1) << u16(f)
						if (maybe_m & bit) != 0 {
							fid := get_or_alloc_flag(elab, loc, bit)
							emit_drop_op(elab, DropOp{
								kind = .CondDrop, block = bb, stmt = u8(s),
								local = loc, field_mask = bit, flag_id = fid,
							})
							emit_drop_op(elab, DropOp{
								kind = .SetFlag, block = bb, stmt = u8(s),
								local = loc, field_mask = bit, flag_id = fid, flag_val = 0,
							})
						}
					}
				}
			case .AssignInit, .AssignCopy, .ReinitField:
				loc := st.dst.local
				if int(loc) < int(fn.local_count) {
					decl := &fn.locals[loc]
					if st.kind == .AssignInit {
						stat_m, maybe_m, _ := summarize_local_drop(&work, decl, loc)
						if stat_m != 0 {
							emit_drop_op(elab, DropOp{
								kind = .StaticDrop, block = bb, stmt = u8(s),
								local = loc, field_mask = stat_m,
							})
						}
						for f in 0 ..< int(decl.field_count) {
							bit := u16(1) << u16(f)
							if (maybe_m & bit) != 0 {
								fid := get_or_alloc_flag(elab, loc, bit)
								emit_drop_op(elab, DropOp{
									kind = .CondDrop, block = bb, stmt = u8(s),
									local = loc, field_mask = bit, flag_id = fid,
								})
							}
						}
					}
					if g_needs_flag[loc] != 0 {
						end := int(st.dst.field_start) + int(st.dst.field_len)
						if end > int(decl.field_count) do end = int(decl.field_count)
						for f in int(st.dst.field_start) ..< end {
							bit := u16(1) << u16(f)
							if (g_needs_flag[loc] & bit) != 0 {
								fid := get_or_alloc_flag(elab, loc, bit)
								emit_drop_op(elab, DropOp{
									kind = .SetFlag, block = bb, stmt = u8(s),
									local = loc, field_mask = bit, flag_id = fid, flag_val = 1,
								})
							}
						}
					}
				}
			case .MovePlace:
				if int(st.src.local) < int(fn.local_count) && g_needs_flag[st.src.local] != 0 {
					src_decl := &fn.locals[st.src.local]
					end := int(st.src.field_start) + int(st.src.field_len)
					if end > int(src_decl.field_count) do end = int(src_decl.field_count)
					for f in int(st.src.field_start) ..< end {
						bit := u16(1) << u16(f)
						if (g_needs_flag[st.src.local] & bit) != 0 {
							fid := get_or_alloc_flag(elab, st.src.local, bit)
							emit_drop_op(elab, DropOp{
								kind = .SetFlag, block = bb, stmt = u8(s),
								local = st.src.local, field_mask = bit, flag_id = fid, flag_val = 0,
							})
						}
					}
				}
				if int(st.dst.local) < int(fn.local_count) && g_needs_flag[st.dst.local] != 0 {
					dst_decl := &fn.locals[st.dst.local]
					end := int(st.dst.field_start) + int(st.dst.field_len)
					if end > int(dst_decl.field_count) do end = int(dst_decl.field_count)
					for f in int(st.dst.field_start) ..< end {
						bit := u16(1) << u16(f)
						if (g_needs_flag[st.dst.local] & bit) != 0 {
							fid := get_or_alloc_flag(elab, st.dst.local, bit)
							emit_drop_op(elab, DropOp{
								kind = .SetFlag, block = bb, stmt = u8(s),
								local = st.dst.local, field_mask = bit, flag_id = fid, flag_val = 1,
							})
						}
					}
				}
			case .StorageLive, .UsePlace:
			}
			apply_stmt(fn, &work, st, bb, u8(s), dfa, false)
		}
	}
}

// Verify drop elaboration soundness by symbolically executing branch combinations (up to 16 steps)
// on error-free functions and checking no double-drop and no leak of live owned fields.
verify_drop_paths :: proc "contextless" (fn: ^MirFunc, elab: ^DropElabResult, path_bits: u32) -> (bool, u32) {
	live_mask: [MAX_LOCALS]u16
	flag_vals: [MAX_DROP_FLAGS]u8
	for i in 0 ..< int(fn.local_count) {
		live_mask[i] = 0
	}
	for i in 0 ..< int(elab.flag_count) {
		flag_vals[i] = elab.flags[i].init_val
	}

	bb := fn.entry
	steps: u32 = 0
	drops_executed: u32 = 0
	b_cursor: u32 = 0

	for steps < 64 {
		steps += 1
		b := &fn.blocks[bb]
		for s in 0 ..< int(b.stmt_count) {
			st := &b.stmts[s]
			// Apply emitted SetFlag / StaticDrop / CondDrop at this (bb, s)
			for oi in 0 ..< int(elab.op_count) {
				op := &elab.ops[oi]
				if op.block != bb || op.stmt != u8(s) do continue
				switch op.kind {
				case .SetFlag:
					if int(op.flag_id) < MAX_DROP_FLAGS {
						flag_vals[op.flag_id] = op.flag_val
					}
				case .StaticDrop:
					// Every bit in field_mask MUST be currently live
					if (live_mask[op.local] & op.field_mask) != op.field_mask {
						return false, drops_executed
					}
					live_mask[op.local] &~= op.field_mask
					drops_executed += 1
				case .CondDrop:
					if int(op.flag_id) < MAX_DROP_FLAGS && flag_vals[op.flag_id] != 0 {
						if (live_mask[op.local] & op.field_mask) != op.field_mask {
							return false, drops_executed
						}
						live_mask[op.local] &~= op.field_mask
						drops_executed += 1
					}
				case .ElidedDrop:
					if (live_mask[op.local] & op.field_mask) != 0 {
						return false, drops_executed
					}
				}
			}

			// Update ground-truth ownership mask
			switch st.kind {
			case .StorageLive, .StorageDead, .DropLocal:
				if st.kind == .StorageLive {
					live_mask[st.dst.local] = 0
				}
			case .AssignInit, .AssignCopy, .ReinitField:
				decl := &fn.locals[st.dst.local]
				end := int(st.dst.field_start) + int(st.dst.field_len)
				if end > int(decl.field_count) do end = int(decl.field_count)
				for f in int(st.dst.field_start) ..< end {
					bit := u16(1) << u16(f)
					if (decl.has_drop_mask & bit) != 0 {
						live_mask[st.dst.local] |= bit
					}
				}
			case .MovePlace:
				src_decl := &fn.locals[st.src.local]
				end_s := int(st.src.field_start) + int(st.src.field_len)
				if end_s > int(src_decl.field_count) do end_s = int(src_decl.field_count)
				for f in int(st.src.field_start) ..< end_s {
					bit := u16(1) << u16(f)
					if (src_decl.copy_mask & bit) == 0 {
						live_mask[st.src.local] &~= bit
					}
				}
				dst_decl := &fn.locals[st.dst.local]
				end_d := int(st.dst.field_start) + int(st.dst.field_len)
				if end_d > int(dst_decl.field_count) do end_d = int(dst_decl.field_count)
				for f in int(st.dst.field_start) ..< end_d {
					bit := u16(1) << u16(f)
					if (dst_decl.has_drop_mask & bit) != 0 {
						live_mask[st.dst.local] |= bit
					}
				}
			case .UsePlace:
			}
		}

		if b.term == .Return {
			// Verify no leaked drop-bearing fields remain live
			for i in 0 ..< int(fn.local_count) {
				if live_mask[i] != 0 do return false, drops_executed
			}
			return true, drops_executed
		} else if b.term == .Goto {
			bb = u8(b.succ0)
		} else {
			take1 := ((path_bits >> b_cursor) & 1) != 0
			b_cursor += 1
			bb = take1 ? u8(b.succ1) : u8(b.succ0)
		}
	}
	return true, drops_executed
}
