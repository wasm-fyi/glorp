package main

MAX_BLOCKS    :: 64
MAX_INSTS     :: 256
MAX_VALS      :: 256
MAX_BLK_INSTS :: 24
MAX_PREDS     :: 8

Op :: enum u8 {
	Nop = 0,
	Const,
	Arg,
	Add,
	Sub,
	Mul,
	Xor,
	And,
	CmpEq,
	CmpNe,
	CmpLt,
	CmpGe,
	Phi,
	Br,
	BrCond,
	Ret,
}

Inst :: struct {
	op:         Op,
	dst:        i32,
	op0:        i32,
	op1:        i32,
	imm0:       i32,
	imm1:       i32,
	n_phi:      i32,
	phi_preds:  [MAX_PREDS]i32,
	phi_vals:   [MAX_PREDS]i32,
}

Block :: struct {
	alive:     bool,
	n_insts:   i32,
	insts:     [MAX_BLK_INSTS]i32,
	succ0:     i32,
	succ1:     i32,
	n_preds:   i32,
	preds:     [MAX_PREDS]i32,
}

CFG :: struct {
	n_blocks: i32,
	n_insts:  i32,
	n_vals:   i32,
	blocks:   [MAX_BLOCKS]Block,
	insts:    [MAX_INSTS]Inst,
}

cfg_init :: proc "contextless" (c: ^CFG) {
	c.n_blocks = 0
	c.n_insts = 0
	c.n_vals = 0
}

cfg_new_block :: proc "contextless" (c: ^CFG) -> i32 {
	if c.n_blocks >= MAX_BLOCKS do return -1
	b := c.n_blocks
	c.n_blocks += 1
	c.blocks[b].alive = true
	c.blocks[b].n_insts = 0
	c.blocks[b].succ0 = -1
	c.blocks[b].succ1 = -1
	c.blocks[b].n_preds = 0
	return b
}

cfg_new_val :: proc "contextless" (c: ^CFG) -> i32 {
	if c.n_vals >= MAX_VALS do return -1
	v := c.n_vals
	c.n_vals += 1
	return v
}

cfg_emit :: proc "contextless" (c: ^CFG, blk: i32, op: Op, dst, op0, op1, imm0, imm1: i32) -> i32 {
	if c.n_insts >= MAX_INSTS || c.blocks[blk].n_insts >= MAX_BLK_INSTS do return -1
	id := c.n_insts
	c.n_insts += 1
	c.insts[id].op = op
	c.insts[id].dst = dst
	c.insts[id].op0 = op0
	c.insts[id].op1 = op1
	c.insts[id].imm0 = imm0
	c.insts[id].imm1 = imm1
	c.insts[id].n_phi = 0
	idx := c.blocks[blk].n_insts
	c.blocks[blk].insts[idx] = id
	c.blocks[blk].n_insts = idx + 1
	if op == .Br {
		c.blocks[blk].succ0 = imm0
		c.blocks[blk].succ1 = -1
	} else if op == .BrCond {
		c.blocks[blk].succ0 = imm0
		c.blocks[blk].succ1 = imm1
	}
	return id
}

cfg_emit_phi :: proc "contextless" (c: ^CFG, blk: i32, dst: i32, p0, v0, p1, v1: i32) -> i32 {
	id := cfg_emit(c, blk, .Phi, dst, -1, -1, 0, 0)
	if id < 0 do return -1
	c.insts[id].n_phi = 2
	c.insts[id].phi_preds[0] = p0
	c.insts[id].phi_vals[0] = v0
	c.insts[id].phi_preds[1] = p1
	c.insts[id].phi_vals[1] = v1
	return id
}

cfg_rebuild_preds :: proc "contextless" (c: ^CFG) {
	for b: i32 = 0; b < c.n_blocks; b += 1 {
		c.blocks[b].n_preds = 0
	}
	for b: i32 = 0; b < c.n_blocks; b += 1 {
		if !c.blocks[b].alive do continue
		s0 := c.blocks[b].succ0
		s1 := c.blocks[b].succ1
		if s0 >= 0 && c.blocks[s0].alive {
			k := c.blocks[s0].n_preds
			if k < MAX_PREDS {
				c.blocks[s0].preds[k] = b
				c.blocks[s0].n_preds = k + 1
			}
		}
		if s1 >= 0 && s1 != s0 && c.blocks[s1].alive {
			k := c.blocks[s1].n_preds
			if k < MAX_PREDS {
				c.blocks[s1].preds[k] = b
				c.blocks[s1].n_preds = k + 1
			}
		}
	}
}

cfg_count_cond_branches :: proc "contextless" (c: ^CFG) -> i32 {
	cnt: i32 = 0
	for b: i32 = 0; b < c.n_blocks; b += 1 {
		if !c.blocks[b].alive || c.blocks[b].n_insts == 0 do continue
		term := c.blocks[b].insts[c.blocks[b].n_insts - 1]
		if c.insts[term].op == .BrCond do cnt += 1
	}
	return cnt
}

eval_cfg :: proc "contextless" (c: ^CFG, args: [4]i32) -> i64 {
	vals: [MAX_VALS]i32
	cur: i32 = 0
	prev: i32 = -1
	steps: i32 = 0

	for cur >= 0 && steps < 512 {
		steps += 1
		if !c.blocks[cur].alive do return -0x7FFFFFFF
		nxt: i32 = -1
		n := c.blocks[cur].n_insts
		for i: i32 = 0; i < n; i += 1 {
			id := c.blocks[cur].insts[i]
			ins := &c.insts[id]
			v0 := ins.op0 >= 0 ? vals[ins.op0] : 0
			v1 := ins.op1 >= 0 ? vals[ins.op1] : 0
			switch ins.op {
			case .Nop:
			case .Const:
				vals[ins.dst] = ins.imm0
			case .Arg:
				vals[ins.dst] = (ins.imm0 >= 0 && ins.imm0 < 4) ? args[ins.imm0] : 0
			case .Add:
				vals[ins.dst] = v0 + v1
			case .Sub:
				vals[ins.dst] = v0 - v1
			case .Mul:
				vals[ins.dst] = v0 * v1
			case .Xor:
				vals[ins.dst] = v0 ~ v1
			case .And:
				vals[ins.dst] = v0 & v1
			case .CmpEq:
				vals[ins.dst] = (v0 == v1) ? 1 : 0
			case .CmpNe:
				vals[ins.dst] = (v0 != v1) ? 1 : 0
			case .CmpLt:
				vals[ins.dst] = (v0 < v1) ? 1 : 0
			case .CmpGe:
				vals[ins.dst] = (v0 >= v1) ? 1 : 0
			case .Phi:
				chosen: i32 = 0
				for k: i32 = 0; k < ins.n_phi; k += 1 {
					if ins.phi_preds[k] == prev {
						chosen = vals[ins.phi_vals[k]]
						break
					}
				}
				vals[ins.dst] = chosen
			case .Br:
				nxt = ins.imm0
				i = n
			case .BrCond:
				nxt = (v0 != 0) ? ins.imm0 : ins.imm1
				i = n
			case .Ret:
				return i64(v0)
			}
		}
		prev = cur
		cur = nxt
	}
	return -0x7FFFFFFE
}
