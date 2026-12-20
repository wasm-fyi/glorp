package main

MAX_VALS   :: 256
MAX_BLOCKS :: 32
MAX_INSNS  :: 256
MAX_PHIS   :: 64
MAX_PREDS  :: 8

Op_Kind :: enum u8 {
	Const,
	Copy,
	Add,
	Sub,
	Xor,
	Mul,
}

Phi_Node :: struct {
	dst:        i32,
	block:      i32,
	num_args:   i32,
	args:       [MAX_PREDS]i32,
	eliminated: bool,
}

Insn :: struct {
	op:   Op_Kind,
	dst:  i32,
	lhs:  i32,
	rhs:  i32, // imm for Const
	dead: bool,
}

Basic_Block :: struct {
	id:         i32,
	insn_start: i32,
	insn_count: i32,
	num_preds:  i32,
	preds:      [MAX_PREDS]i32,
	succ0:      i32,
	succ1:      i32, // -1 if unconditional or return
	cond_val:   i32, // >=0 if conditional branch
	ret_val:    i32, // >=0 if return block (succ0 == -1)
}

SSA_Func :: struct {
	num_vals:   i32,
	num_blocks: i32,
	num_insns:  i32,
	num_phis:   i32,
	blocks:     [MAX_BLOCKS]Basic_Block,
	insns:      [MAX_INSNS]Insn,
	phis:       [MAX_PHIS]Phi_Node,
}

ssa_init :: proc "contextless" (f: ^SSA_Func) {
	f.num_vals = 0
	f.num_blocks = 0
	f.num_insns = 0
	f.num_phis = 0
}

ssa_new_block :: proc "contextless" (f: ^SSA_Func) -> i32 {
	id := f.num_blocks
	if id >= MAX_BLOCKS do return -1
	f.blocks[id] = Basic_Block{
		id         = id,
		insn_start = f.num_insns,
		insn_count = 0,
		num_preds  = 0,
		succ0      = -1,
		succ1      = -1,
		cond_val   = -1,
		ret_val    = -1,
	}
	f.num_blocks += 1
	return id
}

ssa_add_insn :: proc "contextless" (f: ^SSA_Func, blk: i32, op: Op_Kind, lhs: i32, rhs: i32) -> i32 {
	if blk < 0 || blk >= f.num_blocks || f.num_insns >= MAX_INSNS || f.num_vals >= MAX_VALS do return -1
	v := f.num_vals
	f.num_vals += 1
	idx := f.num_insns
	f.insns[idx] = Insn{
		op   = op,
		dst  = v,
		lhs  = lhs,
		rhs  = rhs,
		dead = false,
	}
	f.num_insns += 1
	f.blocks[blk].insn_count += 1
	return v
}

ssa_add_phi :: proc "contextless" (f: ^SSA_Func, blk: i32, args: []i32) -> i32 {
	if blk < 0 || blk >= f.num_blocks || f.num_phis >= MAX_PHIS || f.num_vals >= MAX_VALS do return -1
	if len(args) > MAX_PREDS do return -1
	v := f.num_vals
	f.num_vals += 1
	pid := f.num_phis
	p := &f.phis[pid]
	p.dst = v
	p.block = blk
	p.num_args = i32(len(args))
	p.eliminated = false
	for i in 0..<len(args) {
		p.args[i] = args[i]
	}
	f.num_phis += 1
	return v
}

ssa_eval :: proc "contextless" (f: ^SSA_Func, max_steps: i32) -> (u64, bool) {
	vals: [MAX_VALS]u64
	cur_blk: i32 = 0
	prev_blk: i32 = -1
	steps: i32 = 0

	for steps < max_steps {
		steps += 1
		if cur_blk < 0 || cur_blk >= f.num_blocks do return 0, false
		b := &f.blocks[cur_blk]

		// Resolve incoming phis simultaneously
		if prev_blk >= 0 {
			pred_idx: i32 = -1
			for p_i: i32 = 0; p_i < b.num_preds; p_i += 1 {
				if b.preds[p_i] == prev_blk {
					pred_idx = p_i
					break
				}
			}
			if pred_idx < 0 do return 0, false

			phi_tmp: [MAX_PHIS]u64
			for pi: i32 = 0; pi < f.num_phis; pi += 1 {
				p := &f.phis[pi]
				if !p.eliminated && p.block == cur_blk && pred_idx < p.num_args {
					phi_tmp[pi] = vals[p.args[pred_idx]]
				}
			}
			for pi: i32 = 0; pi < f.num_phis; pi += 1 {
				p := &f.phis[pi]
				if !p.eliminated && p.block == cur_blk && pred_idx < p.num_args {
					vals[p.dst] = phi_tmp[pi]
				}
			}
		}

		// Execute block instructions
		for k: i32 = 0; k < b.insn_count; k += 1 {
			ins := &f.insns[b.insn_start + k]
			if ins.dead do continue
			switch ins.op {
			case .Const:
				vals[ins.dst] = u64(u32(ins.rhs))
			case .Copy:
				vals[ins.dst] = vals[ins.lhs]
			case .Add:
				vals[ins.dst] = vals[ins.lhs] + vals[ins.rhs]
			case .Sub:
				vals[ins.dst] = vals[ins.lhs] - vals[ins.rhs]
			case .Xor:
				vals[ins.dst] = vals[ins.lhs] ~ vals[ins.rhs]
			case .Mul:
				vals[ins.dst] = vals[ins.lhs] * vals[ins.rhs]
			}
		}

		if b.succ0 < 0 {
			if b.ret_val < 0 || b.ret_val >= f.num_vals do return 0, false
			return vals[b.ret_val], true
		}

		prev_blk = cur_blk
		if b.succ1 >= 0 && b.cond_val >= 0 {
			if (vals[b.cond_val] & 1) != 0 {
				cur_blk = b.succ0
			} else {
				cur_blk = b.succ1
			}
		} else {
			cur_blk = b.succ0
		}
	}
	return 0, false
}
