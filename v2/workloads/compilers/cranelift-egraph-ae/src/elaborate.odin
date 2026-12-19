package main

intersect_dom :: proc "contextless" (f: ^Function, b1, b2: i16) -> i16 {
	x := b1
	y := b2
	guard := 0
	for x != y && guard < 64 {
		guard += 1
		for x > y {
			id := f.blocks[x].idom
			if id < 0 || id == x { break }
			x = id
		}
		for y > x {
			id := f.blocks[y].idom
			if id < 0 || id == y { break }
			y = id
		}
	}
	return x
}

dominates :: proc "contextless" (f: ^Function, dom, node: i16) -> bool {
	cur := node
	guard := 0
	for cur >= 0 && guard < 64 {
		if cur == dom { return true }
		if cur == 0 { break }
		cur = f.blocks[cur].idom
		guard += 1
	}
	return false
}

compute_doms_and_loops :: proc "contextless" (f: ^Function) {
	n := int(f.num_blocks)
	for i in 0..<n {
		f.blocks[i].idom = -1
		f.blocks[i].loop_hdr = -1
		f.blocks[i].preheader = -1
	}
	f.blocks[0].idom = 0

	changed := true
	iter := 0
	for changed && iter < 32 {
		changed = false
		iter += 1
		for b in 1..<n {
			blk := &f.blocks[b]
			new_idom: i16 = -1
			for k in 0..<int(blk.num_preds) {
				p := blk.preds[k]
				if f.blocks[p].idom >= 0 {
					if new_idom < 0 {
						new_idom = p
					} else {
						new_idom = intersect_dom(f, p, new_idom)
					}
				}
			}
			if new_idom >= 0 && new_idom != blk.idom {
				blk.idom = new_idom
				changed = true
			}
		}
	}

	// Detect natural loops via back-edges (u -> h where h dominates u)
	for u in 0..<n {
		bu := &f.blocks[u]
		succs := [2]i16{bu.succ0, bu.succ1}
		for s in succs {
			if s >= 0 && dominates(f, s, i16(u)) {
				// s is loop header
				f.blocks[s].loop_hdr = s
				// Find preheader: predecessor of s outside loop (does not have s dominating it)
				hdr_b := &f.blocks[s]
				for pk in 0..<int(hdr_b.num_preds) {
					pred := hdr_b.preds[pk]
					if !dominates(f, s, pred) && hdr_b.preheader < 0 {
						hdr_b.preheader = pred
					}
				}
				// Mark nodes in loop body reachable backward from u before hitting s
				f.blocks[u].loop_hdr = s
				cur := i16(u)
				guard := 0
				for cur != s && cur >= 0 && guard < 32 {
					f.blocks[cur].loop_hdr = s
					cur = f.blocks[cur].idom
					guard += 1
				}
			}
		}
	}
}

ElaborateState :: struct {
	eid_to_val: [MAX_ENODES]i16,
	out_fn:     Function,
	blk_map:    [MAX_BLOCKS]i16,
	hoisted_in: [MAX_BLOCKS][32]i16, // hoisted eids placed at end of preheader blk
	nhoisted:   [MAX_BLOCKS]u8,
}

g_elab: ElaborateState

/// Scoped aegraph DFS over dominator tree (GVN + ISLE rules + LICM detection)
aegraph_dfs :: proc "contextless" (f: ^Function, eg: ^EGraph, blk: i16) {
	eg_push_scope(eg)

	b := &f.blocks[blk]
	// Register block params
	for p in 0..<int(b.num_params) {
		v := b.params[p]
		eg_add_param(eg, v, blk)
	}

	// Process instructions in block
	for k in 0..<int(b.num_insts) {
		inst := &f.insts[b.insts[k]]
		if inst.dead { continue }
		if is_pure_op(inst.op) {
			e0 := inst.args[0] >= 0 ? eg.val_to_eid[inst.args[0]] : -1
			e1 := inst.args[1] >= 0 ? eg.val_to_eid[inst.args[1]] : -1
			e2 := inst.args[2] >= 0 ? eg.val_to_eid[inst.args[2]] : -1

			// Determine target placement block (LICM if loop-invariant pure op!)
			target_blk := blk
			hdr := b.loop_hdr
			if hdr >= 0 && f.blocks[hdr].preheader >= 0 {
				pre := f.blocks[hdr].preheader
				inv := true
				if e0 >= 0 && !dominates(f, eg.nodes[e0].def_blk, pre) { inv = false }
				if e1 >= 0 && !dominates(f, eg.nodes[e1].def_blk, pre) { inv = false }
				if e2 >= 0 && !dominates(f, eg.nodes[e2].def_blk, pre) { inv = false }
				if inv && inst.op != .Copy {
					target_blk = pre
					eg.licm_hoisted += 1
				}
			}

			eid := eg_insert_with_rules(eg, inst.op, e0, e1, e2, inst.imm, target_blk)
			eg.val_to_eid[inst.dst] = eid
		}
	}

	// Recurse on dominator children
	n := int(f.num_blocks)
	for child in 0..<n {
		if i16(child) != blk && f.blocks[child].idom == blk {
			aegraph_dfs(f, eg, i16(child))
		}
	}

	eg_pop_scope(eg)
}

materialize_eid :: proc "contextless" (eg: ^EGraph, out_f: ^Function, cur_blk: i16, eid: i16) -> i16 {
	if eid < 0 { return -1 }
	best := eg.nodes[eid].best_id
	if g_elab.eid_to_val[best] >= 0 {
		return g_elab.eid_to_val[best]
	}

	n := &eg.nodes[best]
	if n.kind == .Param {
		orig_v := i16(n.imm)
		v := g_elab.eid_to_val[best]
		if v >= 0 { return v }
		return orig_v
	}

	// Recursively materialize operands
	v0 := materialize_eid(eg, out_f, cur_blk, n.args[0])
	v1 := materialize_eid(eg, out_f, cur_blk, n.args[1])
	v2 := materialize_eid(eg, out_f, cur_blk, n.args[2])

	emit_blk := cur_blk
	if n.def_blk >= 0 && n.def_blk < cur_blk && dominates(out_f, n.def_blk, cur_blk) {
		// Wait: if hoisted to preheader, emit in cur_blk or preheader if not terminated;
		// since we elaborate in RPO/dominator order, if target blk hasn't emitted terminator yet or we insert before terminator:
		emit_blk = cur_blk
	}

	new_v := emit_pure(out_f, emit_blk, n.op, v0, v1, v2, n.imm)
	g_elab.eid_to_val[best] = new_v
	return new_v
}

elaborate_dfs :: proc "contextless" (orig_f: ^Function, eg: ^EGraph, blk: i16) {
	ob := &orig_f.blocks[blk]
	// Remap block params
	for p in 0..<int(ob.num_params) {
		orig_v := ob.params[p]
		eid := eg.val_to_eid[orig_v]
		new_v := add_block_param(&g_elab.out_fn, blk)
		if eid >= 0 {
			g_elab.eid_to_val[eg.nodes[eid].best_id] = new_v
		}
	}

	// Emit side-effecting / terminator instructions and materialize only live demanded pure e-nodes!
	for k in 0..<int(ob.num_insts) {
		inst := &orig_f.insts[ob.insts[k]]
		if inst.dead || is_pure_op(inst.op) { continue }

		#partial switch inst.op {
		case .Jump:
			jargs: [MAX_JUMPARG]i16
			for j in 0..<int(inst.njargs0) {
				eid := eg.val_to_eid[inst.jargs0[j]]
				jargs[j] = materialize_eid(eg, &g_elab.out_fn, blk, eid)
			}
			emit_jump(&g_elab.out_fn, blk, inst.target0, jargs[:inst.njargs0])

		case .Brif:
			cond_eid := eg.val_to_eid[inst.args[0]]
			cond_v := materialize_eid(eg, &g_elab.out_fn, blk, cond_eid)
			ja0: [MAX_JUMPARG]i16
			for j in 0..<int(inst.njargs0) {
				eid := eg.val_to_eid[inst.jargs0[j]]
				ja0[j] = materialize_eid(eg, &g_elab.out_fn, blk, eid)
			}
			ja1: [MAX_JUMPARG]i16
			for j in 0..<int(inst.njargs1) {
				eid := eg.val_to_eid[inst.jargs1[j]]
				ja1[j] = materialize_eid(eg, &g_elab.out_fn, blk, eid)
			}
			emit_brif(&g_elab.out_fn, blk, cond_v, inst.target0, ja0[:inst.njargs0], inst.target1, ja1[:inst.njargs1])

		case .Return:
			ret_eid := eg.val_to_eid[inst.args[0]]
			ret_v := materialize_eid(eg, &g_elab.out_fn, blk, ret_eid)
			emit_return(&g_elab.out_fn, blk, ret_v)
		}
	}

	// Recurse on dominator children
	n := int(orig_f.num_blocks)
	for child in 0..<n {
		if i16(child) != blk && orig_f.blocks[child].idom == blk {
			elaborate_dfs(orig_f, eg, i16(child))
		}
	}
}

run_aegraph_pass :: proc "contextless" (f: ^Function, eg: ^EGraph) {
	compute_doms_and_loops(f)
	eg_reset(eg)
	aegraph_dfs(f, eg, 0)

	// Elaborate optimized IR into g_elab.out_fn and copy back
	reset_function(&g_elab.out_fn)
	for i in 0..<int(f.num_blocks) {
		new_block(&g_elab.out_fn)
	}
	for i in 0..<MAX_ENODES {
		g_elab.eid_to_val[i] = -1
	}

	elaborate_dfs(f, eg, 0)
	f^ = g_elab.out_fn
	compute_doms_and_loops(f)
}
