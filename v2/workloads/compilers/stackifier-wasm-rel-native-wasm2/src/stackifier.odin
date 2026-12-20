package main

MAX_AST_NODES :: 2048
MAX_SCOPES    :: 512

ScopeKind :: enum u8 {
	BLOCK,
	LOOP,
}

Scope :: struct {
	kind:     ScopeKind,
	target:   i32, // RPO index: for BLOCK, end_excl (target block); for LOOP, start (header)
	start:    i32, // inclusive RPO index
	end_excl: i32, // exclusive RPO index
	id:       i32,
}

AstKind :: enum u8 {
	SEQ,
	BLOCK,
	LOOP,
	LEAF,
	BR,
	BR_IF,
	RET,
}

AstNode :: struct {
	kind:        AstKind,
	bb:          i32, // basic block id for LEAF
	depth:       i32, // De Bruijn label depth for BR / BR_IF
	cond_reg:    u8,
	ret_reg:     u8,
	first_child: i32,
	next_sib:    i32,
	last_child:  i32,
}

AstProgram :: struct {
	nodes:     [MAX_AST_NODES]AstNode,
	num_nodes: i32,
	root:      i32,
}

Stackifier :: struct {
	// DFS / RPO / Dominators
	visited:    [MAX_BLOCKS]bool,
	rpo_order:  [MAX_BLOCKS]i32,
	rpo_pos:    [MAX_BLOCKS]i32,
	rpo_len:    i32,
	idom:       [MAX_BLOCKS]i32,
	preds:      [MAX_BLOCKS][MAX_BLOCKS]bool,
	in_loop:    [MAX_BLOCKS][MAX_BLOCKS]bool, // in_loop[header_bb][member_bb]
	is_header:  [MAX_BLOCKS]bool,
	loop_end:   [MAX_BLOCKS]i32, // max RPO pos in loop

	// Tarjan SCC workspace
	scc_index:  i32,
	scc_low:    [MAX_BLOCKS]i32,
	scc_dfn:    [MAX_BLOCKS]i32,
	scc_on_stk: [MAX_BLOCKS]bool,
	scc_stk:    [MAX_BLOCKS]i32,
	scc_sp:     i32,
	scc_id:     [MAX_BLOCKS]i32,
	num_sccs:   i32,

	// Scope placement
	scopes:     [MAX_SCOPES]Scope,
	num_scopes: i32,

	// Active label stack during AST construction
	lbl_stack:  [MAX_SCOPES]i32, // stores scope index
	lbl_sp:     i32,
}

ast_init :: proc "contextless" (ast: ^AstProgram) {
	ast.num_nodes = 0
	ast.root = ast_alloc(ast, .SEQ)
}

ast_alloc :: proc "contextless" (ast: ^AstProgram, kind: AstKind) -> i32 {
	if ast.num_nodes >= MAX_AST_NODES do return -1
	id := ast.num_nodes
	ast.num_nodes += 1
	ast.nodes[id] = AstNode{
		kind        = kind,
		bb          = -1,
		depth       = -1,
		first_child = -1,
		next_sib    = -1,
		last_child  = -1,
	}
	return id
}

ast_append :: proc "contextless" (ast: ^AstProgram, parent: i32, child: i32) {
	if parent < 0 || child < 0 do return
	p := &ast.nodes[parent]
	if p.first_child < 0 {
		p.first_child = child
		p.last_child = child
	} else {
		ast.nodes[p.last_child].next_sib = child
		p.last_child = child
	}
}

compute_rpo_and_doms :: proc "contextless" (st: ^Stackifier, c: ^CFG) {
	for i in 0..<MAX_BLOCKS {
		st.visited[i] = false
		st.rpo_pos[i] = -1
		st.idom[i] = -1
		for j in 0..<MAX_BLOCKS {
			st.preds[i][j] = false
		}
	}
	st.rpo_len = 0

	// Iterative DFS postorder
	post: [MAX_BLOCKS]i32
	post_len: i32 = 0

	stk_bb: [MAX_BLOCKS]i32
	stk_st: [MAX_BLOCKS]i32
	sp: i32 = 0

	stk_bb[sp] = c.entry
	stk_st[sp] = 0
	sp += 1
	st.visited[c.entry] = true

	for sp > 0 {
		top := sp - 1
		bb := stk_bb[top]
		step := stk_st[top]
		term := c.blocks[bb].term

		next_succ: i32 = -1
		if term.kind == .BR {
			if step == 0 {
				stk_st[top] = 1
				next_succ = term.t_target
			}
		} else if term.kind == .BR_COND {
			if step == 0 {
				stk_st[top] = 1
				next_succ = term.f_target
			} else if step == 1 {
				stk_st[top] = 2
				next_succ = term.t_target
			}
		}

		if next_succ >= 0 && next_succ < c.num_blocks && c.blocks[next_succ].alive {
			st.preds[next_succ][bb] = true
			if !st.visited[next_succ] {
				st.visited[next_succ] = true
				stk_bb[sp] = next_succ
				stk_st[sp] = 0
				sp += 1
			}
		} else if (term.kind == .RET) || (term.kind == .BR && step >= 1) || (term.kind == .BR_COND && step >= 2) {
			post[post_len] = bb
			post_len += 1
			sp -= 1
		}
	}

	// Reverse postorder
	for i in 0..<post_len {
		bb := post[post_len - 1 - i]
		st.rpo_order[i] = bb
		st.rpo_pos[bb] = i
	}
	st.rpo_len = post_len

	// Compute all preds among reachable blocks (note: DFS visited edges already populated,
	// ensure even edges from already-visited nodes are included — yes, we set st.preds before checking visited!)

	// Cooper-Harvey-Kennedy iterative dominators
	st.idom[c.entry] = c.entry
	changed := true
	for changed {
		changed = false
		for i in 1..<st.rpo_len {
			b := st.rpo_order[i]
			new_idom: i32 = -1
			for p in 0..<c.num_blocks {
				if st.preds[b][p] && st.idom[p] >= 0 {
					if new_idom < 0 {
						new_idom = p
					} else {
						// intersect(p, new_idom)
						f1 := p
						f2 := new_idom
						for f1 != f2 {
							for st.rpo_pos[f1] > st.rpo_pos[f2] {
								f1 = st.idom[f1]
							}
							for st.rpo_pos[f2] > st.rpo_pos[f1] {
								f2 = st.idom[f2]
							}
						}
						new_idom = f1
					}
				}
			}
			if new_idom >= 0 && st.idom[b] != new_idom {
				st.idom[b] = new_idom
				changed = true
			}
		}
	}
}

dominates :: proc "contextless" (st: ^Stackifier, a: i32, b: i32) -> bool {
	if a < 0 || b < 0 do return false
	if st.rpo_pos[a] < 0 || st.rpo_pos[b] < 0 do return false
	cur := b
	for cur != a {
		parent := st.idom[cur]
		if parent == cur || parent < 0 do return false
		cur = parent
	}
	return true
}

ncd :: proc "contextless" (st: ^Stackifier, a: i32, b: i32) -> i32 {
	f1 := a
	f2 := b
	for f1 != f2 {
		for st.rpo_pos[f1] > st.rpo_pos[f2] {
			f1 = st.idom[f1]
		}
		for st.rpo_pos[f2] > st.rpo_pos[f1] {
			f2 = st.idom[f2]
		}
	}
	return f1
}

tarjan_dfs_sub :: proc "contextless" (st: ^Stackifier, c: ^CFG, allowed: ^[MAX_BLOCKS]bool, u: i32) {
	st.scc_index += 1
	st.scc_dfn[u] = st.scc_index
	st.scc_low[u] = st.scc_index
	st.scc_stk[st.scc_sp] = u
	st.scc_sp += 1
	st.scc_on_stk[u] = true

	term := c.blocks[u].term
	succs: [2]i32
	ns: i32 = 0
	if term.kind == .BR {
		succs[0] = term.t_target
		ns = 1
	} else if term.kind == .BR_COND {
		succs[0] = term.t_target
		succs[1] = term.f_target
		ns = 2
	}

	for idx in 0..<ns {
		v := succs[idx]
		if v < 0 || !allowed[v] do continue
		if st.scc_dfn[v] == 0 {
			tarjan_dfs_sub(st, c, allowed, v)
			if st.scc_low[v] < st.scc_low[u] {
				st.scc_low[u] = st.scc_low[v]
			}
		} else if st.scc_on_stk[v] {
			if st.scc_dfn[v] < st.scc_low[u] {
				st.scc_low[u] = st.scc_dfn[v]
			}
		}
	}

	if st.scc_low[u] == st.scc_dfn[u] {
		sid := st.num_sccs
		st.num_sccs += 1
		for {
			w := st.scc_stk[st.scc_sp - 1]
			st.scc_sp -= 1
			st.scc_on_stk[w] = false
			st.scc_id[w] = sid
			if w == u do break
		}
	}
}

find_non_dom_backedge :: proc "contextless" (st: ^Stackifier, c: ^CFG) -> (i32, i32, bool) {
	for i in 0..<st.rpo_len {
		u := st.rpo_order[i]
		term := c.blocks[u].term
		if term.kind == .BR {
			v := term.t_target
			if v >= 0 && st.rpo_pos[v] >= 0 && st.rpo_pos[v] <= st.rpo_pos[u] && !dominates(st, v, u) {
				return u, v, true
			}
		} else if term.kind == .BR_COND {
			v1 := term.t_target
			if v1 >= 0 && st.rpo_pos[v1] >= 0 && st.rpo_pos[v1] <= st.rpo_pos[u] && !dominates(st, v1, u) {
				return u, v1, true
			}
			v2 := term.f_target
			if v2 >= 0 && st.rpo_pos[v2] >= 0 && st.rpo_pos[v2] <= st.rpo_pos[u] && !dominates(st, v2, u) {
				return u, v2, true
			}
		}
	}
	return -1, -1, false
}

// Resolve all irreducible multi-entry SCCs via dispatcher splitting on DISP_REG
resolve_irreducible :: proc "contextless" (st: ^Stackifier, c: ^CFG) -> i32 {
	splits: i32 = 0
	for splits < 16 {
		compute_rpo_and_doms(st, c)
		u, v, found := find_non_dom_backedge(st, c)
		if !found do break
		splits += 1

		lca := ncd(st, u, v)
		// Subgraph strictly dominated by lca
		allowed: [MAX_BLOCKS]bool
		for i in 0..<c.num_blocks {
			allowed[i] = st.rpo_pos[i] >= 0 && i != lca && dominates(st, lca, i)
		}

		st.scc_index = 0
		st.scc_sp = 0
		st.num_sccs = 0
		for i in 0..<c.num_blocks {
			st.scc_dfn[i] = 0
			st.scc_low[i] = 0
			st.scc_on_stk[i] = false
			st.scc_id[i] = -1
		}
		for i in 0..<c.num_blocks {
			if allowed[i] && st.scc_dfn[i] == 0 {
				tarjan_dfs_sub(st, c, &allowed, i)
			}
		}

		target_scc := st.scc_id[v]
		in_scc: [MAX_BLOCKS]bool
		for i in 0..<c.num_blocks {
			in_scc[i] = allowed[i] && st.scc_id[i] == target_scc
		}

		// Collect entry nodes of this SCC (nodes in_scc with a reachable predecessor outside in_scc)
		entries: [MAX_BLOCKS]i32
		num_entries: i32 = 0
		for i in 0..<st.rpo_len {
			bb := st.rpo_order[i]
			if !in_scc[bb] do continue
			has_ext := false
			for p in 0..<c.num_blocks {
				if st.preds[bb][p] && !in_scc[p] {
					has_ext = true
					break
				}
			}
			if has_ext || bb == v {
				entries[num_entries] = bb
				num_entries += 1
			}
		}

		if num_entries <= 1 {
			break
		}

		// Create dispatcher chain blocks for entries[0..num_entries-1]
		disp_head := cfg_new_block(c)
		if disp_head < 0 do break

		cur_disp := disp_head
		for idx in 0..<num_entries {
			if idx == num_entries - 1 {
				cfg_set_br(c, cur_disp, entries[idx])
			} else {
				// r13/r12? No! Use DISP_REG and scratch? We must NOT clobber user r0..r14!
				// Wait: we need a cmp without clobbering user regs!
				// Let's check: we can store comparison result in DISP_REG? No, if we overwrite DISP_REG
				// at step 0, step 1 loses DISP_REG!
				// Instead, reserve r14? No, user CFG uses r14 as fuel!
				// Even better: add a dedicated hidden DISP_CMP_REG (let's check MAX_REGS: 16 -> r0..r14 user?
				// User uses r0..r14, r15 is DISP_REG; let's check if r8..r9 are used by procedural CFG:
				// Let's check cfg.odin: procedural CFG uses r0..r7 and r10..r14! r8, r9 are FREE in procedural CFG,
				// OR even cleaner: extend MAX_REGS :: 18 (r15 = DISP_REG, r16 = DISP_CONST, r17 = DISP_COND)!)
				// Yes! Compiler-introduced temporaries r16, r17 never collide with user registers r0..r14!
				cfg_add_insn(c, cur_disp, Insn{op = .CONST, dst = 16, imm = idx})
				cfg_add_insn(c, cur_disp, Insn{op = .EQ, dst = 17, lhs = DISP_REG, rhs = 16})
				next_disp := cfg_new_block(c)
				if next_disp < 0 do break
				cfg_set_br_cond(c, cur_disp, 17, entries[idx], next_disp)
				cur_disp = next_disp
			}
		}

		// Create external & internal trampolines for each entry
		ext_tramp: [MAX_BLOCKS]i32
		int_tramp: [MAX_BLOCKS]i32
		for idx in 0..<num_entries {
			te := cfg_new_block(c)
			ti := cfg_new_block(c)
			if te < 0 || ti < 0 do break
			cfg_add_insn(c, te, Insn{op = .CONST, dst = DISP_REG, imm = idx})
			cfg_set_br(c, te, disp_head)
			cfg_add_insn(c, ti, Insn{op = .CONST, dst = DISP_REG, imm = idx})
			cfg_set_br(c, ti, disp_head)
			ext_tramp[entries[idx]] = te
			int_tramp[entries[idx]] = ti
		}

		is_entry: [MAX_BLOCKS]bool
		for idx in 0..<num_entries {
			is_entry[entries[idx]] = true
		}

		// Redirect edges from pre-existing blocks (0 .. disp_head-1) into entries
		orig_n := disp_head
		for bb in 0..<orig_n {
			if !c.blocks[bb].alive || st.rpo_pos[bb] < 0 do continue
			term := &c.blocks[bb].term
			if term.kind == .BR {
				tgt := term.t_target
				if tgt >= 0 && is_entry[tgt] {
					term.t_target = in_scc[bb] ? int_tramp[tgt] : ext_tramp[tgt]
				}
			} else if term.kind == .BR_COND {
				t1 := term.t_target
				if t1 >= 0 && is_entry[t1] {
					term.t_target = in_scc[bb] ? int_tramp[t1] : ext_tramp[t1]
				}
				t2 := term.f_target
				if t2 >= 0 && is_entry[t2] {
					term.f_target = in_scc[bb] ? int_tramp[t2] : ext_tramp[t2]
				}
			}
		}
	}
	return splits
}

// Recompute loop-preserving RPO so every natural loop forms a contiguous RPO interval
compute_loop_preserving_rpo :: proc "contextless" (st: ^Stackifier, c: ^CFG) {
	compute_rpo_and_doms(st, c)

	for i in 0..<MAX_BLOCKS {
		st.is_header[i] = false
		st.loop_end[i] = -1
		for j in 0..<MAX_BLOCKS {
			st.in_loop[i][j] = false
		}
	}

	// Find natural loops from back-edges u -> h
	for i in 0..<st.rpo_len {
		u := st.rpo_order[i]
		term := c.blocks[u].term
		targets: [2]i32
		nt: i32 = 0
		if term.kind == .BR {
			targets[0] = term.t_target
			nt = 1
		} else if term.kind == .BR_COND {
			targets[0] = term.t_target
			targets[1] = term.f_target
			nt = 2
		}
		for k in 0..<nt {
			h := targets[k]
			if h >= 0 && dominates(st, h, u) {
				st.is_header[h] = true
				st.in_loop[h][h] = true
				if !st.in_loop[h][u] {
					work: [MAX_BLOCKS]i32
					wp: i32 = 0
					st.in_loop[h][u] = true
					work[wp] = u
					wp += 1
					for wp > 0 {
						wp -= 1
						cur := work[wp]
						for p in 0..<c.num_blocks {
							if st.preds[cur][p] && !st.in_loop[h][p] {
								st.in_loop[h][p] = true
								work[wp] = p
								wp += 1
							}
						}
					}
				}
			}
		}
	}

	// Build loop-contiguous topological order (Kahn over DAG without back-edges,
	// prioritizing ready nodes inside the most recently emitted active loop header).
	in_deg: [MAX_BLOCKS]i32
	is_back: [MAX_BLOCKS][MAX_BLOCKS]bool
	for i in 0..<st.rpo_len {
		u := st.rpo_order[i]
		term := c.blocks[u].term
		if term.kind == .BR {
			v := term.t_target
			if v >= 0 && dominates(st, v, u) {
				is_back[u][v] = true
			}
		} else if term.kind == .BR_COND {
			v1 := term.t_target
			v2 := term.f_target
			if v1 >= 0 && dominates(st, v1, u) do is_back[u][v1] = true
			if v2 >= 0 && dominates(st, v2, u) do is_back[u][v2] = true
		}
	}

	for i in 0..<st.rpo_len {
		b := st.rpo_order[i]
		deg: i32 = 0
		for p in 0..<c.num_blocks {
			if st.preds[b][p] && !is_back[p][b] {
				deg += 1
			}
		}
		in_deg[b] = deg
	}

	base_pos: [MAX_BLOCKS]i32
	for i in 0..<st.rpo_len {
		base_pos[st.rpo_order[i]] = i
	}

	new_order: [MAX_BLOCKS]i32
	emitted: [MAX_BLOCKS]bool
	emit_seq: [MAX_BLOCKS]i32
	for i in 0..<c.num_blocks {
		emitted[i] = false
		emit_seq[i] = -1
	}

	n_out: i32 = 0
	for n_out < st.rpo_len {
		best_b: i32 = -1
		best_hdr_seq: i32 = -2
		best_base: i32 = MAX_BLOCKS + 1

		for i in 0..<st.rpo_len {
			b := st.rpo_order[i]
			if emitted[b] || in_deg[b] != 0 do continue

			// Find most recently emitted enclosing loop header containing b
			max_h_seq: i32 = -1
			for h in 0..<c.num_blocks {
				if st.is_header[h] && st.in_loop[h][b] && emit_seq[h] > max_h_seq {
					max_h_seq = emit_seq[h]
				}
			}

			if max_h_seq > best_hdr_seq || (max_h_seq == best_hdr_seq && base_pos[b] < best_base) {
				best_hdr_seq = max_h_seq
				best_base = base_pos[b]
				best_b = b
			}
		}

		if best_b < 0 do break
		emitted[best_b] = true
		emit_seq[best_b] = n_out
		new_order[n_out] = best_b
		n_out += 1

		term := c.blocks[best_b].term
		if term.kind == .BR {
			v := term.t_target
			if v >= 0 && !is_back[best_b][v] {
				in_deg[v] -= 1
			}
		} else if term.kind == .BR_COND {
			v1 := term.t_target
			v2 := term.f_target
			if v1 >= 0 && !is_back[best_b][v1] {
				in_deg[v1] -= 1
			}
			if v2 >= 0 && v2 != v1 && !is_back[best_b][v2] {
				in_deg[v2] -= 1
			}
		}
	}

	if n_out == st.rpo_len {
		for i in 0..<n_out {
			bb := new_order[i]
			st.rpo_order[i] = bb
			st.rpo_pos[bb] = i
		}
	}

	// Compute loop_end[h] in final RPO
	for h in 0..<c.num_blocks {
		if !st.is_header[h] do continue
		max_p: i32 = st.rpo_pos[h]
		for b in 0..<c.num_blocks {
			if st.in_loop[h][b] && st.rpo_pos[b] > max_p {
				max_p = st.rpo_pos[b]
			}
		}
		st.loop_end[h] = max_p
	}
}

add_scope :: proc "contextless" (st: ^Stackifier, kind: ScopeKind, target: i32, start: i32, end_excl: i32) {
	if st.num_scopes >= MAX_SCOPES do return
	id := st.num_scopes
	st.scopes[id] = Scope{
		kind     = kind,
		target   = target,
		start    = start,
		end_excl = end_excl,
		id       = id,
	}
	st.num_scopes += 1
}

find_label_depth :: proc "contextless" (st: ^Stackifier, kind: ScopeKind, target_rpo: i32) -> i32 {
	for i := st.lbl_sp - 1; i >= 0; i -= 1 {
		sc := st.scopes[st.lbl_stack[i]]
		if sc.kind == kind && sc.target == target_rpo {
			return (st.lbl_sp - 1) - i
		}
	}
	return -1
}

stackify_cfg :: proc "contextless" (st: ^Stackifier, c: ^CFG, ast: ^AstProgram) -> (i32, bool) {
	splits := resolve_irreducible(st, c)
	compute_loop_preserving_rpo(st, c)

	// Verify reducibility after splitting
	_, _, bad := find_non_dom_backedge(st, c)
	if bad do return splits, false

	st.num_scopes = 0

	// 1. Register LOOP scopes
	for i in 0..<st.rpo_len {
		h := st.rpo_order[i]
		if st.is_header[h] {
			add_scope(st, .LOOP, i, i, st.loop_end[h] + 1)
		}
	}

	// 2. Collect forward branch targets needing BLOCK scopes
	// For each target RPO position t (1..rpo_len-1), compute earliest source pos s
	earliest_src: [MAX_BLOCKS]i32
	needs_block: [MAX_BLOCKS]bool
	for i in 0..<MAX_BLOCKS {
		earliest_src[i] = st.rpo_len
		needs_block[i] = false
	}

	for u_pos in 0..<st.rpo_len {
		u := st.rpo_order[u_pos]
		term := c.blocks[u].term
		if term.kind == .BR {
			v := term.t_target
			v_pos := st.rpo_pos[v]
			if v_pos > u_pos + 1 {
				needs_block[v_pos] = true
				if u_pos < earliest_src[v_pos] do earliest_src[v_pos] = u_pos
			}
		} else if term.kind == .BR_COND {
			t_pos := st.rpo_pos[term.t_target]
			f_pos := st.rpo_pos[term.f_target]
			if t_pos > u_pos + 1 {
				needs_block[t_pos] = true
				if u_pos < earliest_src[t_pos] do earliest_src[t_pos] = u_pos
			}
			// If f_pos > u_pos + 1, it also needs explicit br(f) -> BLOCK
			if f_pos > u_pos + 1 {
				needs_block[f_pos] = true
				if u_pos < earliest_src[f_pos] do earliest_src[f_pos] = u_pos
			}
		}
	}

	// Place BLOCK scopes in increasing order of target v_pos, pulling start leftward to avoid crossing
	for v_pos in 1..<st.rpo_len {
		if !needs_block[v_pos] do continue
		start := earliest_src[v_pos]
		changed := true
		for changed {
			changed = false
			for s_idx in 0..<st.num_scopes {
				sc := st.scopes[s_idx]
				// If sc partially overlaps [start, v_pos): sc.start < start < sc.end_excl < v_pos
				if sc.start < start && start < sc.end_excl && sc.end_excl < v_pos {
					start = sc.start
					changed = true
				}
			}
		}
		add_scope(st, .BLOCK, v_pos, start, v_pos)
	}

	// Build AST using lexical scope stack
	ast_init(ast)
	st.lbl_sp = 0

	// Stack of AST container nodes corresponding to lbl_stack + root
	container_stk: [MAX_SCOPES + 1]i32
	container_stk[0] = ast.root
	cont_sp: i32 = 1

	for pos in 0..=st.rpo_len {
		// 1. Close scopes ending at `pos` (innermost first = top of lbl_stack)
		for st.lbl_sp > 0 {
			top_sc := st.scopes[st.lbl_stack[st.lbl_sp - 1]]
			if top_sc.end_excl == pos {
				st.lbl_sp -= 1
				cont_sp -= 1
			} else {
				break
			}
		}

		if pos == st.rpo_len do break

		// 2. Open scopes starting at `pos` (outermost first: larger end_excl first; if tie, BLOCK before LOOP)
		to_open: [MAX_SCOPES]i32
		n_open: i32 = 0
		for s_idx in 0..<st.num_scopes {
			if st.scopes[s_idx].start == pos {
				to_open[n_open] = s_idx
				n_open += 1
			}
		}
		// Sort descending by (end_excl, kind == BLOCK ? 1 : 0)
		for i in 0..<n_open {
			for j := i + 1; j < n_open; j += 1 {
				a := st.scopes[to_open[i]]
				b := st.scopes[to_open[j]]
				a_k := i32(a.kind == .BLOCK ? 1 : 0)
				b_k := i32(b.kind == .BLOCK ? 1 : 0)
				if b.end_excl > a.end_excl || (b.end_excl == a.end_excl && b_k > a_k) {
					tmp := to_open[i]
					to_open[i] = to_open[j]
					to_open[j] = tmp
				}
			}
		}

		for i in 0..<n_open {
			s_idx := to_open[i]
			sc := st.scopes[s_idx]
			node := ast_alloc(ast, sc.kind == .BLOCK ? .BLOCK : .LOOP)
			ast_append(ast, container_stk[cont_sp - 1], node)
			st.lbl_stack[st.lbl_sp] = s_idx
			st.lbl_sp += 1
			container_stk[cont_sp] = node
			cont_sp += 1
		}

		// 3. Emit leaf basic block and terminator branches
		bb := st.rpo_order[pos]
		leaf := ast_alloc(ast, .LEAF)
		ast.nodes[leaf].bb = bb
		ast_append(ast, container_stk[cont_sp - 1], leaf)

		term := c.blocks[bb].term
		if term.kind == .RET {
			ret_n := ast_alloc(ast, .RET)
			ast.nodes[ret_n].ret_reg = term.ret_reg
			ast_append(ast, container_stk[cont_sp - 1], ret_n)
		} else if term.kind == .BR {
			t_pos := st.rpo_pos[term.t_target]
			if t_pos <= pos {
				d := find_label_depth(st, .LOOP, t_pos)
				if d < 0 do return splits * 10 + 2, false
				br_n := ast_alloc(ast, .BR)
				ast.nodes[br_n].depth = d
				ast_append(ast, container_stk[cont_sp - 1], br_n)
			} else if t_pos > pos + 1 {
				d := find_label_depth(st, .BLOCK, t_pos)
				if d < 0 do return splits * 10 + 3, false
				br_n := ast_alloc(ast, .BR)
				ast.nodes[br_n].depth = d
				ast_append(ast, container_stk[cont_sp - 1], br_n)
			}
		} else {
			t_pos := st.rpo_pos[term.t_target]
			f_pos := st.rpo_pos[term.f_target]
			// True branch
			if t_pos <= pos {
				d := find_label_depth(st, .LOOP, t_pos)
				if d < 0 do return splits * 10 + 4, false
				br_n := ast_alloc(ast, .BR_IF)
				ast.nodes[br_n].depth = d
				ast.nodes[br_n].cond_reg = term.cond_reg
				ast_append(ast, container_stk[cont_sp - 1], br_n)
			} else if t_pos > pos + 1 {
				d := find_label_depth(st, .BLOCK, t_pos)
				if d < 0 do return splits * 10 + 5, false
				br_n := ast_alloc(ast, .BR_IF)
				ast.nodes[br_n].depth = d
				ast.nodes[br_n].cond_reg = term.cond_reg
				ast_append(ast, container_stk[cont_sp - 1], br_n)
			} else {
				// t_pos == pos + 1, but f_pos != pos + 1:
				// Emit inverted? Wait: if t_pos == pos + 1 and f_pos == pos + 1, nothing needed.
				// If t_pos == pos + 1 and f_pos != pos + 1:
				// Wait! If we fall through on cond!=0, and branch to f_pos on cond==0!
				// How without inverting? Emit: block { br_if(cond, 0); br(f_pos+1) }!
				// Even simpler: if t_pos == pos + 1 and f_pos != pos + 1, emit a local BLOCK around br(f_pos) with br_if(cond, 0)!
				if f_pos != pos + 1 {
					blk := ast_alloc(ast, .BLOCK)
					ast_append(ast, container_stk[cont_sp - 1], blk)
					br_if0 := ast_alloc(ast, .BR_IF)
					ast.nodes[br_if0].depth = 0
					ast.nodes[br_if0].cond_reg = term.cond_reg
					ast_append(ast, blk, br_if0)

					fd := find_label_depth(st, f_pos <= pos ? .LOOP : .BLOCK, f_pos)
					if fd < 0 do return splits * 10 + 6, false
					br_f := ast_alloc(ast, .BR)
					ast.nodes[br_f].depth = fd + 1 // +1 for inner blk!
					ast_append(ast, blk, br_f)
				}
			}

			// False branch when t_pos != pos + 1
			if t_pos != pos + 1 {
				if f_pos <= pos {
					d := find_label_depth(st, .LOOP, f_pos)
					if d < 0 do return splits * 10 + 7, false
					br_n := ast_alloc(ast, .BR)
					ast.nodes[br_n].depth = d
					ast_append(ast, container_stk[cont_sp - 1], br_n)
				} else if f_pos > pos + 1 {
					d := find_label_depth(st, .BLOCK, f_pos)
					if d < 0 do return splits * 10 + 8, false
					br_n := ast_alloc(ast, .BR)
					ast.nodes[br_n].depth = d
					ast_append(ast, container_stk[cont_sp - 1], br_n)
				}
			}
		}
	}

	return splits, st.lbl_sp == 0
}
