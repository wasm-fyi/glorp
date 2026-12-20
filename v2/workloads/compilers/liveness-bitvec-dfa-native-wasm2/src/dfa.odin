package main

DFAState :: struct {
	// Backward liveness matrices (indexed by variable)
	live_use: [MAX_BLOCKS]BitVec,
	live_def: [MAX_BLOCKS]BitVec,
	live_in:  [MAX_BLOCKS]BitVec,
	live_out: [MAX_BLOCKS]BitVec,

	// Forward reaching definitions matrices (indexed by def_id)
	rd_gen:   [MAX_BLOCKS]BitVec,
	rd_kill:  [MAX_BLOCKS]BitVec,
	rd_in:    [MAX_BLOCKS]BitVec,
	rd_out:   [MAX_BLOCKS]BitVec,

	// All definitions per variable (for constructing rd_kill)
	var_defs: [MAX_VARS]BitVec,

	// Worklist ring buffer
	wl_buf:   [MAX_BLOCKS * 4]u16,
	in_wl:    [MAX_BLOCKS]bool,
}

DFAResult :: struct {
	live_iters:  u32,
	reach_iters: u32,
	dead_defs:   u32,
	live_bits:   u32,
	reach_bits:  u32,
	valid_fp:    bool,
}

dfa_build_local_sets :: proc "contextless" (c: ^CFG, s: ^DFAState) {
	for v in 0 ..< c.num_vars {
		bv_zero(&s.var_defs[v])
	}
	for i in 0 ..< c.num_insns {
		ins := &c.insns[i]
		if ins.def_var >= 0 && ins.def_id >= 0 {
			bv_set(&s.var_defs[ins.def_var], int(ins.def_id))
		}
	}

	for b in 0 ..< c.num_blocks {
		bv_zero(&s.live_use[b])
		bv_zero(&s.live_def[b])
		bv_zero(&s.live_in[b])
		bv_zero(&s.live_out[b])

		bv_zero(&s.rd_gen[b])
		bv_zero(&s.rd_kill[b])
		bv_zero(&s.rd_in[b])
		bv_zero(&s.rd_out[b])

		blk := &c.blocks[b]
		start := int(blk.insn_start)
		end := start + int(blk.insn_count)

		// Liveness: use[B] = uses before any def in B; def[B] = all defs in B
		for i in start ..< end {
			ins := &c.insns[i]
			if ins.use1 >= 0 && !bv_test(&s.live_def[b], int(ins.use1)) {
				bv_set(&s.live_use[b], int(ins.use1))
			}
			if ins.use2 >= 0 && !bv_test(&s.live_def[b], int(ins.use2)) {
				bv_set(&s.live_use[b], int(ins.use2))
			}
			if ins.def_var >= 0 {
				bv_set(&s.live_def[b], int(ins.def_var))
			}
		}

		// Reaching definitions: track latest def_id per variable in reverse order
		seen_var: BitVec
		bv_zero(&seen_var)
		for idx := end - 1; idx >= start; idx -= 1 {
			ins := &c.insns[idx]
			if ins.def_var >= 0 && ins.def_id >= 0 {
				v := int(ins.def_var)
				d := int(ins.def_id)
				if !bv_test(&seen_var, v) {
					bv_set(&seen_var, v)
					bv_set(&s.rd_gen[b], d)
					bv_or_into(&s.rd_kill[b], &s.var_defs[v])
					bv_clear(&s.rd_kill[b], d)
				}
			}
		}
	}
}

dfa_solve :: proc "contextless" (c: ^CFG, s: ^DFAState) -> DFAResult {
	res: DFAResult
	dfa_build_local_sets(c, s)

	wl_cap :: MAX_BLOCKS * 4

	// 1. Backward Liveness Dataflow over postorder worklist
	for b in 0 ..< c.num_blocks {
		s.in_wl[b] = false
	}
	head := 0
	tail := 0
	for i in 0 ..< c.po_len {
		b := c.postorder[i]
		s.wl_buf[tail] = b
		tail = (tail + 1) % wl_cap
		s.in_wl[b] = true
	}

	for head != tail {
		b := int(s.wl_buf[head])
		head = (head + 1) % wl_cap
		s.in_wl[b] = false
		res.live_iters += 1

		new_out: BitVec
		bv_zero(&new_out)
		blk := &c.blocks[b]
		for si in 0 ..< int(blk.num_succs) {
			succ := int(blk.succs[si])
			bv_or_into(&new_out, &s.live_in[succ])
		}
		bv_copy(&s.live_out[b], &new_out)

		if bv_transfer(&s.live_in[b], &s.live_use[b], &s.live_out[b], &s.live_def[b]) {
			for pi in 0 ..< int(blk.num_preds) {
				pred := int(blk.preds[pi])
				if !s.in_wl[pred] {
					s.wl_buf[tail] = u16(pred)
					tail = (tail + 1) % wl_cap
					s.in_wl[pred] = true
				}
			}
		}
	}

	// 2. Forward Reaching Definitions Dataflow over RPO worklist
	for b in 0 ..< c.num_blocks {
		s.in_wl[b] = false
	}
	head = 0
	tail = 0
	for i in 0 ..< c.po_len {
		b := c.rpo[i]
		s.wl_buf[tail] = b
		tail = (tail + 1) % wl_cap
		s.in_wl[b] = true
	}

	for head != tail {
		b := int(s.wl_buf[head])
		head = (head + 1) % wl_cap
		s.in_wl[b] = false
		res.reach_iters += 1

		new_in: BitVec
		bv_zero(&new_in)
		blk := &c.blocks[b]
		for pi in 0 ..< int(blk.num_preds) {
			pred := int(blk.preds[pi])
			bv_or_into(&new_in, &s.rd_out[pred])
		}
		bv_copy(&s.rd_in[b], &new_in)

		if bv_transfer(&s.rd_out[b], &s.rd_gen[b], &s.rd_in[b], &s.rd_kill[b]) {
			for si in 0 ..< int(blk.num_succs) {
				succ := int(blk.succs[si])
				if !s.in_wl[succ] {
					s.wl_buf[tail] = u16(succ)
					tail = (tail + 1) % wl_cap
					s.in_wl[succ] = true
				}
			}
		}
	}

	// 3. Verify fixed-point invariant and count dead definitions via backward per-block liveness
	res.valid_fp = true
	for i in 0 ..< c.po_len {
		b := int(c.rpo[i])
		blk := &c.blocks[b]

		chk_out: BitVec
		bv_zero(&chk_out)
		for si in 0 ..< int(blk.num_succs) {
			bv_or_into(&chk_out, &s.live_in[blk.succs[si]])
		}
		chk_in: BitVec
		bv_and_not_into(&chk_in, &chk_out, &s.live_def[b])
		bv_or_into(&chk_in, &s.live_use[b])
		if !bv_eq(&chk_out, &s.live_out[b]) || !bv_eq(&chk_in, &s.live_in[b]) {
			res.valid_fp = false
		}

		// Backward pass inside block to detect dead definitions
		cur_live: BitVec
		bv_copy(&cur_live, &s.live_out[b])
		start := int(blk.insn_start)
		end := start + int(blk.insn_count)
		for idx := end - 1; idx >= start; idx -= 1 {
			ins := &c.insns[idx]
			if ins.def_var >= 0 {
				if !bv_test(&cur_live, int(ins.def_var)) {
					res.dead_defs += 1
				}
				bv_clear(&cur_live, int(ins.def_var))
			}
			if ins.use1 >= 0 {
				bv_set(&cur_live, int(ins.use1))
			}
			if ins.use2 >= 0 {
				bv_set(&cur_live, int(ins.use2))
			}
		}

		res.live_bits += bv_popcount(&s.live_in[b]) + bv_popcount(&s.live_out[b])
		res.reach_bits += bv_popcount(&s.rd_in[b]) + bv_popcount(&s.rd_out[b])
	}

	return res
}
