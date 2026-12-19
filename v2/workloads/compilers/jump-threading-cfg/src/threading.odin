package main

MAX_FACTS     :: 16
MAX_DUP_INSTS :: 8

PredKind :: enum u8 {
	Eq = 0,
	Ne,
	Lt,
	Ge,
}

TriBool :: enum u8 {
	Unknown = 0,
	True,
	False,
}

Fact :: struct {
	var_id: i32,
	kind:   PredKind,
	cval:   i32,
}

FactSet :: struct {
	reachable: bool,
	count:     i32,
	facts:     [MAX_FACTS]Fact,
}

ThreadingStats :: struct {
	threaded_edges:  i32,
	folded_branches: i32,
	blocks_duped:    i32,
	blocks_pruned:   i32,
}

factset_add :: proc "contextless" (fs: ^FactSet, var_id: i32, kind: PredKind, cval: i32) {
	if var_id < 0 do return
	for i: i32 = 0; i < fs.count; i += 1 {
		if fs.facts[i].var_id == var_id && fs.facts[i].kind == kind && fs.facts[i].cval == cval {
			return
		}
	}
	if fs.count < MAX_FACTS {
		fs.facts[fs.count] = Fact{var_id, kind, cval}
		fs.count += 1
	}
}

// Intersects two FactSets at a join point: keeps only facts implied by BOTH incoming paths.
factset_intersect :: proc "contextless" (a, b: ^FactSet) -> FactSet {
	if !a.reachable do return b^
	if !b.reachable do return a^
	out := FactSet{reachable = true, count = 0}
	for i: i32 = 0; i < a.count; i += 1 {
		f := a.facts[i]
		for j: i32 = 0; j < b.count; j += 1 {
			g := b.facts[j]
			if f.var_id == g.var_id && f.kind == g.kind && f.cval == g.cval {
				factset_add(&out, f.var_id, f.kind, f.cval)
				break
			}
		}
	}
	return out
}

eval_fact_implication :: proc "contextless" (f: Fact, q_kind: PredKind, q_cval: i32) -> TriBool {
	switch f.kind {
	case .Eq:
		switch q_kind {
		case .Eq: return (f.cval == q_cval) ? .True : .False
		case .Ne: return (f.cval != q_cval) ? .True : .False
		case .Lt: return (f.cval <  q_cval) ? .True : .False
		case .Ge: return (f.cval >= q_cval) ? .True : .False
		}
	case .Ne:
		if q_kind == .Eq && f.cval == q_cval do return .False
		if q_kind == .Ne && f.cval == q_cval do return .True
	case .Lt:
		// Known x < f.cval
		switch q_kind {
		case .Eq: if q_cval >= f.cval do return .False
		case .Ne: if q_cval >= f.cval do return .True
		case .Lt: if f.cval <= q_cval do return .True
		case .Ge: if f.cval <= q_cval do return .False
		}
	case .Ge:
		// Known x >= f.cval
		switch q_kind {
		case .Eq: if q_cval < f.cval do return .False
		case .Ne: if q_cval < f.cval do return .True
		case .Lt: if f.cval >= q_cval do return .False
		case .Ge: if f.cval >= q_cval do return .True
		}
	}
	return .Unknown
}

factset_query :: proc "contextless" (fs: ^FactSet, var_id: i32, q_kind: PredKind, q_cval: i32) -> TriBool {
	if !fs.reachable do return .Unknown
	for i: i32 = 0; i < fs.count; i += 1 {
		if fs.facts[i].var_id == var_id {
			res := eval_fact_implication(fs.facts[i], q_kind, q_cval)
			if res != .Unknown do return res
		}
	}
	return .Unknown
}

// Resolves a conditional SSA value against known edge facts and optional local phi/const defs.
resolve_cond_on_facts :: proc "contextless" (
	c: ^CFG,
	blk: i32,
	pred_blk: i32,
	cond_val: i32,
	fs: ^FactSet,
	const_known: ^[MAX_VALS]bool,
	const_val: ^[MAX_VALS]i32,
	def_inst: ^[MAX_VALS]i32,
) -> TriBool {
	if cond_val < 0 do return .Unknown
	if const_known[cond_val] {
		return (const_val[cond_val] != 0) ? .True : .False
	}
	di := def_inst[cond_val]
	if di < 0 do return .Unknown
	ins := &c.insts[di]

	// If cond_val is a Phi in `blk`, unwrap via pred_blk (or directly when n_phi == 1)
	if ins.op == .Phi {
		if ins.n_phi == 1 {
			return resolve_cond_on_facts(c, blk, -1, ins.phi_vals[0], fs, const_known, const_val, def_inst)
		}
		if pred_blk >= 0 {
			for k: i32 = 0; k < ins.n_phi; k += 1 {
				if ins.phi_preds[k] == pred_blk {
					return resolve_cond_on_facts(c, blk, -1, ins.phi_vals[k], fs, const_known, const_val, def_inst)
				}
			}
		}
	}

	if ins.op == .CmpEq || ins.op == .CmpNe || ins.op == .CmpLt || ins.op == .CmpGe {
		pk: PredKind = .Eq
		switch ins.op {
		case .CmpEq: pk = .Eq
		case .CmpNe: pk = .Ne
		case .CmpLt: pk = .Lt
		case .CmpGe: pk = .Ge
		case .Nop, .Const, .Arg, .Add, .Sub, .Mul, .Xor, .And, .Phi, .Br, .BrCond, .Ret:
		}
		lhs := ins.op0
		rhs := ins.op1
		// Check if lhs is a Phi in blk and resolve through pred_blk (or single-entry phi)!
		if lhs >= 0 && def_inst[lhs] >= 0 && c.insts[def_inst[lhs]].op == .Phi {
			pins := &c.insts[def_inst[lhs]]
			if pins.n_phi == 1 {
				lhs = pins.phi_vals[0]
			} else if pred_blk >= 0 {
				for k: i32 = 0; k < pins.n_phi; k += 1 {
					if pins.phi_preds[k] == pred_blk {
						lhs = pins.phi_vals[k]
						break
					}
				}
			}
		}
		if lhs >= 0 && const_known[lhs] && rhs >= 0 && const_known[rhs] {
			lv := const_val[lhs]
			rv := const_val[rhs]
			switch pk {
			case .Eq: return (lv == rv) ? .True : .False
			case .Ne: return (lv != rv) ? .True : .False
			case .Lt: return (lv <  rv) ? .True : .False
			case .Ge: return (lv >= rv) ? .True : .False
			}
		}
		if rhs >= 0 && const_known[rhs] {
			return factset_query(fs, lhs, pk, const_val[rhs])
		}
		if lhs >= 0 && const_known[lhs] {
			// Flip comparison: c < rhs => rhs > c (i.e. rhs >= c+1), etc.
			lc := const_val[lhs]
			switch pk {
			case .Eq: return factset_query(fs, rhs, .Eq, lc)
			case .Ne: return factset_query(fs, rhs, .Ne, lc)
			case .Lt: return factset_query(fs, rhs, .Ge, lc + 1)
			case .Ge: return factset_query(fs, rhs, .Lt, lc + 1)
			}
		}
	}
	return .Unknown
}

prune_unreachable_blocks :: proc "contextless" (c: ^CFG, stats: ^ThreadingStats) {
	reach: [MAX_BLOCKS]bool
	q: [MAX_BLOCKS]i32
	qh, qt: i32 = 0, 0
	if c.n_blocks > 0 && c.blocks[0].alive {
		reach[0] = true
		q[qt] = 0
		qt += 1
	}
	for qh < qt {
		u := q[qh]
		qh += 1
		s0 := c.blocks[u].succ0
		s1 := c.blocks[u].succ1
		if s0 >= 0 && c.blocks[s0].alive && !reach[s0] {
			reach[s0] = true
			q[qt] = s0
			qt += 1
		}
		if s1 >= 0 && c.blocks[s1].alive && !reach[s1] {
			reach[s1] = true
			q[qt] = s1
			qt += 1
		}
	}
	for b: i32 = 0; b < c.n_blocks; b += 1 {
		if c.blocks[b].alive && !reach[b] {
			c.blocks[b].alive = false
			stats.blocks_pruned += 1
		}
	}
	// Remove dead predecessors from Phi nodes
	for b: i32 = 0; b < c.n_blocks; b += 1 {
		if !c.blocks[b].alive do continue
		for i: i32 = 0; i < c.blocks[b].n_insts; i += 1 {
			ins := &c.insts[c.blocks[b].insts[i]]
			if ins.op != .Phi do continue
			w: i32 = 0
			for k: i32 = 0; k < ins.n_phi; k += 1 {
				p := ins.phi_preds[k]
				if p >= 0 && c.blocks[p].alive && (c.blocks[p].succ0 == b || c.blocks[p].succ1 == b) {
					ins.phi_preds[w] = p
					ins.phi_vals[w] = ins.phi_vals[k]
					w += 1
				}
			}
			ins.n_phi = w
		}
	}
}

redirect_edge :: proc "contextless" (c: ^CFG, from_b, old_to, new_to: i32) {
	if c.blocks[from_b].n_insts == 0 do return
	term := &c.insts[c.blocks[from_b].insts[c.blocks[from_b].n_insts - 1]]
	if term.op == .Br {
		if term.imm0 == old_to do term.imm0 = new_to
		c.blocks[from_b].succ0 = term.imm0
	} else if term.op == .BrCond {
		if term.imm0 == old_to do term.imm0 = new_to
		if term.imm1 == old_to do term.imm1 = new_to
		c.blocks[from_b].succ0 = term.imm0
		c.blocks[from_b].succ1 = term.imm1
	}
}

add_phi_edge :: proc "contextless" (c: ^CFG, target_blk, orig_pred, new_pred: i32, val_map: ^[MAX_VALS]i32) {
	if target_blk < 0 || !c.blocks[target_blk].alive do return
	for i: i32 = 0; i < c.blocks[target_blk].n_insts; i += 1 {
		ins := &c.insts[c.blocks[target_blk].insts[i]]
		if ins.op != .Phi do continue
		for k: i32 = 0; k < ins.n_phi; k += 1 {
			if ins.phi_preds[k] == orig_pred {
				if ins.n_phi < MAX_PREDS {
					ov := ins.phi_vals[k]
					nv := (ov >= 0 && val_map[ov] >= 0) ? val_map[ov] : ov
					ins.phi_preds[ins.n_phi] = new_pred
					ins.phi_vals[ins.n_phi] = nv
					ins.n_phi += 1
				}
				break
			}
		}
	}
}

g_blk_facts:  [MAX_BLOCKS]FactSet
g_edge_facts: [MAX_BLOCKS][MAX_BLOCKS]FactSet

prepend_phi_pair :: proc "contextless" (c: ^CFG, blk: i32, dst, p0, v0, p1, v1: i32) -> i32 {
	if c.n_insts >= MAX_INSTS || c.blocks[blk].n_insts >= MAX_BLK_INSTS do return -1
	id := c.n_insts
	c.n_insts += 1
	c.insts[id].op = .Phi
	c.insts[id].dst = dst
	c.insts[id].op0 = -1
	c.insts[id].op1 = -1
	c.insts[id].n_phi = 2
	c.insts[id].phi_preds[0] = p0
	c.insts[id].phi_vals[0] = v0
	c.insts[id].phi_preds[1] = p1
	c.insts[id].phi_vals[1] = v1
	n := c.blocks[blk].n_insts
	for i := n; i > 0; i -= 1 {
		c.blocks[blk].insts[i] = c.blocks[blk].insts[i - 1]
	}
	c.blocks[blk].insts[0] = id
	c.blocks[blk].n_insts = n + 1
	return id
}

// Rewrites uses of values defined in `orig_b` within blocks dominated by `target` (specifically
// `target` and blocks only reachable from entry through `target`) by inserting a Phi in `target`.
fix_ssa_after_threading :: proc "contextless" (c: ^CFG, orig_b, b_dup, target: i32, val_map: ^[MAX_VALS]i32) {
	if target < 0 || !c.blocks[target].alive do return
	// Find blocks reachable from entry (0) WITHOUT passing through `target`
	reach_no_target: [MAX_BLOCKS]bool
	q: [MAX_BLOCKS]i32
	qh, qt: i32 = 0, 0
	if c.blocks[0].alive && 0 != target {
		reach_no_target[0] = true
		q[qt] = 0
		qt += 1
	}
	for qh < qt {
		u := q[qh]
		qh += 1
		s0 := c.blocks[u].succ0
		s1 := c.blocks[u].succ1
		if s0 >= 0 && s0 != target && c.blocks[s0].alive && !reach_no_target[s0] {
			reach_no_target[s0] = true
			q[qt] = s0
			qt += 1
		}
		if s1 >= 0 && s1 != target && c.blocks[s1].alive && !reach_no_target[s1] {
			reach_no_target[s1] = true
			q[qt] = s1
			qt += 1
		}
	}

	// For each value defined in `orig_b`, check if it is used in any block dominated by `target`
	for i: i32 = 0; i < c.blocks[orig_b].n_insts; i += 1 {
		def_id := c.blocks[orig_b].insts[i]
		old_v := c.insts[def_id].dst
		if old_v < 0 do continue
		dup_v := val_map[old_v]
		if dup_v < 0 || dup_v == old_v do continue

		used_in_dom := false
		for b: i32 = 0; b < c.n_blocks && !used_in_dom; b += 1 {
			if !c.blocks[b].alive || reach_no_target[b] do continue
			for j: i32 = 0; j < c.blocks[b].n_insts; j += 1 {
				ins := &c.insts[c.blocks[b].insts[j]]
				if ins.op == .Phi {
					for k: i32 = 0; k < ins.n_phi; k += 1 {
						if ins.phi_vals[k] == old_v { used_in_dom = true; break }
					}
				} else if ins.op0 == old_v || ins.op1 == old_v {
					used_in_dom = true
					break
				}
			}
		}
		if !used_in_dom do continue

		nv := cfg_new_val(c)
		if nv < 0 do continue
		prepend_phi_pair(c, target, nv, orig_b, old_v, b_dup, dup_v)
		for b: i32 = 0; b < c.n_blocks; b += 1 {
			if !c.blocks[b].alive || reach_no_target[b] do continue
			for j: i32 = 0; j < c.blocks[b].n_insts; j += 1 {
				id := c.blocks[b].insts[j]
				ins := &c.insts[id]
				if ins.dst == nv do continue // skip the phi we just inserted
				if ins.op == .Phi {
					for k: i32 = 0; k < ins.n_phi; k += 1 {
						if ins.phi_vals[k] == old_v do ins.phi_vals[k] = nv
					}
				} else {
					if ins.op0 == old_v do ins.op0 = nv
					if ins.op1 == old_v do ins.op1 = nv
				}
			}
		}
	}
}

run_jump_threading :: proc "contextless" (c: ^CFG) -> ThreadingStats {
	stats := ThreadingStats{}

	const_known: [MAX_VALS]bool
	const_val:   [MAX_VALS]i32
	def_inst:    [MAX_VALS]i32

	for round: i32 = 0; round < 6; round += 1 {
		cfg_rebuild_preds(c)
		for i: i32 = 0; i < MAX_VALS; i += 1 {
			const_known[i] = false
			const_val[i] = 0
			def_inst[i] = -1
		}
		for b: i32 = 0; b < c.n_blocks; b += 1 {
			g_blk_facts[b] = FactSet{}
			for j: i32 = 0; j < c.n_blocks; j += 1 {
				g_edge_facts[b][j] = FactSet{}
			}
			if !c.blocks[b].alive do continue
			for i: i32 = 0; i < c.blocks[b].n_insts; i += 1 {
				id := c.blocks[b].insts[i]
				ins := &c.insts[id]
				if ins.dst >= 0 {
					def_inst[ins.dst] = id
					if ins.op == .Const {
						const_known[ins.dst] = true
						const_val[ins.dst] = ins.imm0
					}
				}
			}
		}

		// Propagate path-sensitive facts forward across CFG edges
		for pass: i32 = 0; pass < 4; pass += 1 {
			for b: i32 = 0; b < c.n_blocks; b += 1 {
				if !c.blocks[b].alive do continue
				fs := FactSet{}
				if b == 0 {
					fs.reachable = true
				} else {
					for p: i32 = 0; p < c.blocks[b].n_preds; p += 1 {
						pred := c.blocks[b].preds[p]
						if g_edge_facts[pred][b].reachable {
							fs = factset_intersect(&fs, &g_edge_facts[pred][b])
						}
					}
				}
				g_blk_facts[b] = fs
				if !fs.reachable || c.blocks[b].n_insts == 0 do continue

				term := &c.insts[c.blocks[b].insts[c.blocks[b].n_insts - 1]]
				if term.op == .Br {
					g_edge_facts[b][term.imm0] = fs
				} else if term.op == .BrCond {
					t_fs := fs
					f_fs := fs
					cv := term.op0
					if cv >= 0 && def_inst[cv] >= 0 {
						cins := &c.insts[def_inst[cv]]
						if cins.op0 >= 0 && cins.op1 >= 0 && const_known[cins.op1] {
							lhs := cins.op0
							rk := const_val[cins.op1]
							switch cins.op {
							case .CmpEq:
								factset_add(&t_fs, lhs, .Eq, rk)
								factset_add(&f_fs, lhs, .Ne, rk)
							case .CmpNe:
								factset_add(&t_fs, lhs, .Ne, rk)
								factset_add(&f_fs, lhs, .Eq, rk)
							case .CmpLt:
								factset_add(&t_fs, lhs, .Lt, rk)
								factset_add(&f_fs, lhs, .Ge, rk)
							case .CmpGe:
								factset_add(&t_fs, lhs, .Ge, rk)
								factset_add(&f_fs, lhs, .Lt, rk)
							case .Nop, .Const, .Arg, .Add, .Sub, .Mul, .Xor, .And, .Phi, .Br, .BrCond, .Ret:
							}
						}
					}
					g_edge_facts[b][term.imm0] = t_fs
					g_edge_facts[b][term.imm1] = f_fs
				}
			}
		}

		changed := false
		for b: i32 = 0; b < c.n_blocks; b += 1 {
			if !c.blocks[b].alive || c.blocks[b].n_insts == 0 do continue
			term := &c.insts[c.blocks[b].insts[c.blocks[b].n_insts - 1]]
			if term.op != .BrCond do continue

			// Case A: Already implied at block entry (or single predecessor)
			res_blk := resolve_cond_on_facts(c, b, -1, term.op0, &g_blk_facts[b], &const_known, &const_val, &def_inst)
			if res_blk != .Unknown {
				target := (res_blk == .True) ? term.imm0 : term.imm1
				term.op = .Br
				term.op0 = -1
				term.imm0 = target
				term.imm1 = -1
				c.blocks[b].succ0 = target
				c.blocks[b].succ1 = -1
				stats.folded_branches += 1
				changed = true
				break
			}

			// Case B: Check each incoming edge P -> B for correlated predicate or phi-correlated condition
			if c.blocks[b].n_insts > MAX_DUP_INSTS + 2 do continue
			if c.blocks[b].n_preds < 2 do continue

			for p_idx: i32 = 0; p_idx < c.blocks[b].n_preds; p_idx += 1 {
				pred := c.blocks[b].preds[p_idx]
				if pred == b do continue
				res_edge := resolve_cond_on_facts(c, b, pred, term.op0, &g_edge_facts[pred][b], &const_known, &const_val, &def_inst)
				if res_edge == .Unknown do continue

				target := (res_edge == .True) ? term.imm0 : term.imm1
				if target == b do continue

				// Duplicate small block B into B_dup for edge pred -> B_dup -> target
				if c.n_blocks >= MAX_BLOCKS || c.n_insts + c.blocks[b].n_insts + 2 >= MAX_INSTS do break
				b_dup := cfg_new_block(c)
				val_map: [MAX_VALS]i32
				for v: i32 = 0; v < MAX_VALS; v += 1 do val_map[v] = -1

				for i: i32 = 0; i < c.blocks[b].n_insts; i += 1 {
					orig := &c.insts[c.blocks[b].insts[i]]
					if orig.op == .Phi {
						// Resolve Phi directly to incoming value from `pred`!
						chosen: i32 = orig.phi_vals[0]
						for k: i32 = 0; k < orig.n_phi; k += 1 {
							if orig.phi_preds[k] == pred {
								chosen = orig.phi_vals[k]
								break
							}
						}
						if orig.dst >= 0 {
							val_map[orig.dst] = (chosen >= 0 && val_map[chosen] >= 0) ? val_map[chosen] : chosen
						}
						continue
					}
					if orig.op == .BrCond {
						cfg_emit(c, b_dup, .Br, -1, -1, -1, target, -1)
						continue
					}
					nd: i32 = -1
					if orig.dst >= 0 {
						nd = cfg_new_val(c)
						val_map[orig.dst] = nd
					}
					no0 := (orig.op0 >= 0 && val_map[orig.op0] >= 0) ? val_map[orig.op0] : orig.op0
					no1 := (orig.op1 >= 0 && val_map[orig.op1] >= 0) ? val_map[orig.op1] : orig.op1
					cfg_emit(c, b_dup, orig.op, nd, no0, no1, orig.imm0, orig.imm1)
				}

				redirect_edge(c, pred, b, b_dup)
				// Update Phi nodes in `target` (add edge from b_dup mirroring b)
				add_phi_edge(c, target, b, b_dup, &val_map)
				fix_ssa_after_threading(c, b, b_dup, target, &val_map)
				stats.threaded_edges += 1
				stats.blocks_duped += 1
				changed = true
				break
			}
			if changed do break
		}

		prune_unreachable_blocks(c, &stats)
		if !changed do break
	}

	return stats
}
