package main

MAX_BLOCKS  :: 32
MAX_INSTS   :: 256
MAX_VALUES  :: 256
MAX_PARAMS  :: 4
MAX_JUMPARG :: 4

Opcode :: enum u8 {
	Nop = 0,
	Iconst,
	Iadd,
	Isub,
	Imul,
	Band,
	Bor,
	Bxor,
	Ishl,
	Ushr,
	Sshr,
	Sext8,
	Sext16,
	Sext32,
	IcmpEq,
	IcmpSlt,
	Select,
	Copy,
	// Control / side-effect skeleton ops:
	Jump,
	Brif,
	Return,
}

is_pure_op :: proc "contextless" (op: Opcode) -> bool {
	#partial switch op {
	case .Iconst, .Iadd, .Isub, .Imul, .Band, .Bor, .Bxor, .Ishl, .Ushr, .Sshr,
	     .Sext8, .Sext16, .Sext32, .IcmpEq, .IcmpSlt, .Select, .Copy:
		return true
	}
	return false
}

Inst :: struct {
	op:       Opcode,
	dst:      i16, // value id or -1
	args:     [3]i16,
	num_args: u8,
	imm:      i64,
	target0:  i16, // jump/brif true target block
	target1:  i16, // brif false target block
	jargs0:   [MAX_JUMPARG]i16,
	njargs0:  u8,
	jargs1:   [MAX_JUMPARG]i16,
	njargs1:  u8,
	dead:     bool,
}

Block :: struct {
	params:     [MAX_PARAMS]i16,
	num_params: u8,
	insts:      [64]i16, // indices into Function.insts
	num_insts:  u16,
	preds:      [4]i16,
	num_preds:  u8,
	succ0:      i16,
	succ1:      i16,
	idom:       i16,
	loop_hdr:   i16, // -1 if not in loop, else loop header block id
	preheader:  i16, // for loop header, preheader block id or -1
}

Function :: struct {
	blocks:     [MAX_BLOCKS]Block,
	num_blocks: u16,
	insts:      [MAX_INSTS]Inst,
	num_insts:  u16,
	num_values: u16,
	val_blk:    [MAX_VALUES]i16, // defining block of each value
}

reset_function :: proc "contextless" (f: ^Function) {
	f.num_blocks = 0
	f.num_insts = 0
	f.num_values = 0
	for i in 0..<MAX_BLOCKS {
		f.blocks[i].num_params = 0
		f.blocks[i].num_insts = 0
		f.blocks[i].num_preds = 0
		f.blocks[i].succ0 = -1
		f.blocks[i].succ1 = -1
		f.blocks[i].idom = -1
		f.blocks[i].loop_hdr = -1
		f.blocks[i].preheader = -1
	}
	for i in 0..<MAX_VALUES {
		f.val_blk[i] = -1
	}
}

new_block :: proc "contextless" (f: ^Function) -> i16 {
	id := i16(f.num_blocks)
	f.num_blocks += 1
	return id
}

add_block_param :: proc "contextless" (f: ^Function, blk: i16) -> i16 {
	v := i16(f.num_values)
	f.num_values += 1
	f.val_blk[v] = blk
	b := &f.blocks[blk]
	b.params[b.num_params] = v
	b.num_params += 1
	return v
}

emit_pure :: proc "contextless" (f: ^Function, blk: i16, op: Opcode, a0: i16 = -1, a1: i16 = -1, a2: i16 = -1, imm: i64 = 0) -> i16 {
	v := i16(f.num_values)
	f.num_values += 1
	f.val_blk[v] = blk

	idx := i16(f.num_insts)
	f.num_insts += 1
	inst := &f.insts[idx]
	inst.op = op
	inst.dst = v
	inst.args = {a0, a1, a2}
	cnt: u8 = 0
	if a0 >= 0 { cnt += 1 }
	if a1 >= 0 { cnt += 1 }
	if a2 >= 0 { cnt += 1 }
	inst.num_args = cnt
	inst.imm = imm
	inst.target0 = -1
	inst.target1 = -1
	inst.njargs0 = 0
	inst.njargs1 = 0
	inst.dead = false

	b := &f.blocks[blk]
	b.insts[b.num_insts] = idx
	b.num_insts += 1
	return v
}

emit_jump :: proc "contextless" (f: ^Function, blk: i16, target: i16, jargs: []i16) {
	idx := i16(f.num_insts)
	f.num_insts += 1
	inst := &f.insts[idx]
	inst.op = .Jump
	inst.dst = -1
	inst.num_args = 0
	inst.target0 = target
	inst.target1 = -1
	inst.njargs0 = u8(len(jargs))
	for i in 0..<len(jargs) {
		inst.jargs0[i] = jargs[i]
	}
	inst.njargs1 = 0
	inst.dead = false

	b := &f.blocks[blk]
	b.insts[b.num_insts] = idx
	b.num_insts += 1
	b.succ0 = target

	tb := &f.blocks[target]
	if tb.num_preds < 4 {
		tb.preds[tb.num_preds] = blk
		tb.num_preds += 1
	}
}

emit_brif :: proc "contextless" (f: ^Function, blk: i16, cond: i16, t0: i16, ja0: []i16, t1: i16, ja1: []i16) {
	idx := i16(f.num_insts)
	f.num_insts += 1
	inst := &f.insts[idx]
	inst.op = .Brif
	inst.dst = -1
	inst.args = {cond, -1, -1}
	inst.num_args = 1
	inst.target0 = t0
	inst.target1 = t1
	inst.njargs0 = u8(len(ja0))
	for i in 0..<len(ja0) {
		inst.jargs0[i] = ja0[i]
	}
	inst.njargs1 = u8(len(ja1))
	for i in 0..<len(ja1) {
		inst.jargs1[i] = ja1[i]
	}
	inst.dead = false

	b := &f.blocks[blk]
	b.insts[b.num_insts] = idx
	b.num_insts += 1
	b.succ0 = t0
	b.succ1 = t1

	tb0 := &f.blocks[t0]
	if tb0.num_preds < 4 {
		tb0.preds[tb0.num_preds] = blk
		tb0.num_preds += 1
	}
	if t1 != t0 {
		tb1 := &f.blocks[t1]
		if tb1.num_preds < 4 {
			tb1.preds[tb1.num_preds] = blk
			tb1.num_preds += 1
		}
	}
}

emit_return :: proc "contextless" (f: ^Function, blk: i16, val: i16) {
	idx := i16(f.num_insts)
	f.num_insts += 1
	inst := &f.insts[idx]
	inst.op = .Return
	inst.dst = -1
	inst.args = {val, -1, -1}
	inst.num_args = 1
	inst.target0 = -1
	inst.target1 = -1
	inst.njargs0 = 0
	inst.njargs1 = 0
	inst.dead = false

	b := &f.blocks[blk]
	b.insts[b.num_insts] = idx
	b.num_insts += 1
}

/// Concrete multi-value interpreter verifying exact IR semantics
eval_ir :: proc "contextless" (f: ^Function, entry_args: []i64) -> (i64, bool) {
	vals: [MAX_VALUES]i64
	b := &f.blocks[0]
	for i in 0..<int(b.num_params) {
		if i < len(entry_args) {
			vals[b.params[i]] = entry_args[i]
		}
	}

	cur_blk: i16 = 0
	steps := 0
	for cur_blk >= 0 && steps < 4096 {
		steps += 1
		blk := &f.blocks[cur_blk]
		next_blk: i16 = -1

		for k in 0..<int(blk.num_insts) {
			inst := &f.insts[blk.insts[k]]
			if inst.dead { continue }
			a0 := inst.args[0] >= 0 ? vals[inst.args[0]] : 0
			a1 := inst.args[1] >= 0 ? vals[inst.args[1]] : 0
			a2 := inst.args[2] >= 0 ? vals[inst.args[2]] : 0

			#partial switch inst.op {
			case .Nop:
			case .Iconst:
				vals[inst.dst] = inst.imm
			case .Iadd:
				vals[inst.dst] = a0 + a1
			case .Isub:
				vals[inst.dst] = a0 - a1
			case .Imul:
				vals[inst.dst] = a0 * a1
			case .Band:
				vals[inst.dst] = a0 & a1
			case .Bor:
				vals[inst.dst] = a0 | a1
			case .Bxor:
				vals[inst.dst] = a0 ~ a1
			case .Ishl:
				vals[inst.dst] = a0 << (u64(a1) & 63)
			case .Ushr:
				vals[inst.dst] = i64(u64(a0) >> (u64(a1) & 63))
			case .Sshr:
				vals[inst.dst] = a0 >> (u64(a1) & 63)
			case .Sext8:
				vals[inst.dst] = i64(i8(a0))
			case .Sext16:
				vals[inst.dst] = i64(i16(a0))
			case .Sext32:
				vals[inst.dst] = i64(i32(a0))
			case .IcmpEq:
				vals[inst.dst] = a0 == a1 ? 1 : 0
			case .IcmpSlt:
				vals[inst.dst] = a0 < a1 ? 1 : 0
			case .Select:
				vals[inst.dst] = a0 != 0 ? a1 : a2
			case .Copy:
				vals[inst.dst] = a0
			case .Jump:
				tmp: [MAX_JUMPARG]i64
				for j in 0..<int(inst.njargs0) {
					tmp[j] = vals[inst.jargs0[j]]
				}
				tb := &f.blocks[inst.target0]
				for j in 0..<int(inst.njargs0) {
					vals[tb.params[j]] = tmp[j]
				}
				next_blk = inst.target0
			case .Brif:
				if a0 != 0 {
					tmp: [MAX_JUMPARG]i64
					for j in 0..<int(inst.njargs0) {
						tmp[j] = vals[inst.jargs0[j]]
					}
					tb := &f.blocks[inst.target0]
					for j in 0..<int(inst.njargs0) {
						vals[tb.params[j]] = tmp[j]
					}
					next_blk = inst.target0
				} else {
					tmp: [MAX_JUMPARG]i64
					for j in 0..<int(inst.njargs1) {
						tmp[j] = vals[inst.jargs1[j]]
					}
					tb := &f.blocks[inst.target1]
					for j in 0..<int(inst.njargs1) {
						vals[tb.params[j]] = tmp[j]
					}
					next_blk = inst.target1
				}
			case .Return:
				return a0, true
			}
		}
		cur_blk = next_blk
	}
	return 0, false
}
