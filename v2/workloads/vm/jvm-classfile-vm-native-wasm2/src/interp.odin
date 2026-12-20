package main

// JVM Stack-Frame Bytecode Interpreter with Vtable Dispatch & Exception Unwinding.

MAX_FRAMES       :: 96
MAX_FRAME_LOCALS :: 24
MAX_FRAME_STACK  :: 32

Frame :: struct {
	class_id:   i32,
	method_idx: i32,
	pc:         u32,
	max_locals: u16,
	sp:         i32,
	locals:     [MAX_FRAME_LOCALS]Slot,
	stack:      [MAX_FRAME_STACK]Slot,
}

JVM :: struct {
	class_count:   i32,
	classes:       [MAX_CLASSES]Class_Meta,
	utf8_used:     u32,
	utf8_pool:     [MAX_UTF8_POOL]u8,
	code_used:     u32,
	code_pool:     [MAX_CODE_POOL]u8,

	heap:          Heap,

	frame_count:   i32,
	frames:        [MAX_FRAMES]Frame,

	pending_exc:   i32,
	cls_arith_exc: i32,
	cls_npe:       i32,
	cls_oob_exc:   i32,
	cls_cce_exc:   i32,

	// Execution telemetry folded into verification checksum
	instr_count:     u64,
	vtable_calls:    u64,
	exc_throws:      u64,
	exc_catches:     u64,
	fault:           bool,
}

jvm_reset :: proc "contextless" (vm: ^JVM) {
	vm.class_count = 0
	vm.utf8_used = 0
	vm.code_used = 0
	vm.frame_count = 0
	vm.pending_exc = NULL_REF
	vm.cls_arith_exc = -1
	vm.cls_npe = -1
	vm.cls_oob_exc = -1
	vm.cls_cce_exc = -1
	vm.instr_count = 0
	vm.vtable_calls = 0
	vm.exc_throws = 0
	vm.exc_catches = 0
	vm.fault = false
	heap_init(&vm.heap)
}

frame_push :: proc "contextless" (f: ^Frame, s: Slot) {
	f.stack[f.sp] = s
	f.sp += 1
}

frame_pop :: proc "contextless" (f: ^Frame) -> Slot {
	f.sp -= 1
	return f.stack[f.sp]
}

frame_push_long :: proc "contextless" (f: ^Frame, v: i64) {
	lo := i32(u32(v & 0xffffffff))
	hi := i32(u32((u64(v) >> 32) & 0xffffffff))
	frame_push(f, slot_int(lo))
	frame_push(f, slot_int(hi))
}

frame_pop_long :: proc "contextless" (f: ^Frame) -> i64 {
	hi := u64(u32(frame_pop(f).raw))
	lo := u64(u32(frame_pop(f).raw))
	return i64((hi << 32) | lo)
}

code_u8 :: proc "contextless" (vm: ^JVM, base: u32, pc: ^u32) -> u8 {
	v := vm.code_pool[base + pc^]
	pc^ += 1
	return v
}

code_i8 :: proc "contextless" (vm: ^JVM, base: u32, pc: ^u32) -> i32 {
	b := code_u8(vm, base, pc)
	return i32(i8(b))
}

code_u16 :: proc "contextless" (vm: ^JVM, base: u32, pc: ^u32) -> u16 {
	hi := u16(code_u8(vm, base, pc))
	lo := u16(code_u8(vm, base, pc))
	return (hi << 8) | lo
}

code_i16 :: proc "contextless" (vm: ^JVM, base: u32, pc: ^u32) -> i32 {
	return i32(i16(code_u16(vm, base, pc)))
}

code_i32_at :: proc "contextless" (vm: ^JVM, base: u32, pos: u32) -> i32 {
	b0 := u32(vm.code_pool[base + pos])
	b1 := u32(vm.code_pool[base + pos + 1])
	b2 := u32(vm.code_pool[base + pos + 2])
	b3 := u32(vm.code_pool[base + pos + 3])
	return i32((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
}

throw_exception_ref :: proc "contextless" (vm: ^JVM, exc_ref: i32, throw_pc: u32) -> bool {
	vm.exc_throws += 1
	if exc_ref == NULL_REF {
		vm.fault = true
		return false
	}
	exc_cid := vm.heap.objs[exc_ref].class_id
	vm.pending_exc = exc_ref

	// Unwind active call frames searching each method's exception_table
	first := true
	for vm.frame_count > 0 {
		f := &vm.frames[vm.frame_count - 1]
		cls := &vm.classes[f.class_id]
		meth := &cls.methods[f.method_idx]
		// For current frame use throw_pc; for caller frames f.pc points right after invoke, so check f.pc - 1
		check_pc := first ? throw_pc : (f.pc > 0 ? f.pc - 1 : 0)
		first = false

		for e in 0..<int(meth.exc_count) {
			ent := meth.exc_table[e]
			if check_pc >= u32(ent.start_pc) && check_pc < u32(ent.end_pc) {
				matched := false
				if ent.catch_type == 0 {
					matched = true
				} else {
					catch_cid := resolve_cp_class(vm, f.class_id, ent.catch_type)
					if is_subclass(vm, exc_cid, catch_cid) {
						matched = true
					}
				}
				if matched {
					f.sp = 0
					frame_push(f, slot_ref(exc_ref))
					f.pc = u32(ent.handler_pc)
					vm.pending_exc = NULL_REF
					vm.exc_catches += 1
					return true
				}
			}
		}

		// No handler in this frame -> pop frame and unwind to caller
		vm.frame_count -= 1
	}

	vm.fault = true
	return false
}

throw_builtin :: proc "contextless" (vm: ^JVM, exc_cid: i32, code_val: i32, throw_pc: u32) -> bool {
	if exc_cid < 0 {
		vm.fault = true
		return false
	}
	ref := heap_new_instance(vm, exc_cid)
	if ref == NULL_REF {
		vm.fault = true
		return false
	}
	// Throwable.code is field offset 0
	vm.heap.objs[ref].fields[0] = slot_int(code_val)
	return throw_exception_ref(vm, ref, throw_pc)
}

push_call_frame :: proc "contextless" (vm: ^JVM, target_cid: i32, target_midx: i32, total_arg_slots: i32) -> bool {
	if int(vm.frame_count) >= MAX_FRAMES {
		vm.fault = true
		return false
	}
	caller := &vm.frames[vm.frame_count - 1]
	callee := &vm.frames[vm.frame_count]
	meth := &vm.classes[target_cid].methods[target_midx]
	if !meth.has_code {
		vm.fault = true
		return false
	}
	callee.class_id = target_cid
	callee.method_idx = target_midx
	callee.pc = 0
	callee.max_locals = meth.max_locals
	callee.sp = 0
	for i in 0..<int(meth.max_locals) {
		callee.locals[i] = Slot{is_ref = false, raw = 0}
	}
	// Transfer arguments from caller operand stack to callee locals[0..total_arg_slots-1]
	base_sp := caller.sp - total_arg_slots
	for i in 0..<int(total_arg_slots) {
		callee.locals[i] = caller.stack[base_sp + i32(i)]
	}
	caller.sp = base_sp
	vm.frame_count += 1
	return true
}

// Execute a static method entry point and return its i32 result (or i64 via out_long).
jvm_invoke_static :: proc "contextless" (vm: ^JVM, cid: i32, midx: i32, args: []Slot) -> (i64, bool) {
	meth := &vm.classes[cid].methods[midx]
	if !meth.has_code do return 0, false

	vm.frame_count = 1
	f0 := &vm.frames[0]
	f0.class_id = cid
	f0.method_idx = midx
	f0.pc = 0
	f0.max_locals = meth.max_locals
	f0.sp = 0
	for i in 0..<MAX_FRAME_LOCALS {
		f0.locals[i] = Slot{is_ref = false, raw = 0}
	}
	for i in 0..<len(args) {
		f0.locals[i] = args[i]
	}

	ret_val: i64 = 0

	for vm.frame_count > 0 && !vm.fault {
		f := &vm.frames[vm.frame_count - 1]
		cls := &vm.classes[f.class_id]
		cm := &cls.methods[f.method_idx]
		base := cm.code_offset
		op_pc := f.pc
		op := code_u8(vm, base, &f.pc)
		vm.instr_count += 1

		switch op {
		case 0x00: // nop
		case 0x01: // aconst_null
			frame_push(f, slot_ref(NULL_REF))
		case 0x02..=0x08: // iconst_m1 .. iconst_5
			frame_push(f, slot_int(i32(op) - 0x03))
		case 0x09: // lconst_0
			frame_push_long(f, 0)
		case 0x0a: // lconst_1
			frame_push_long(f, 1)
		case 0x10: // bipush
			frame_push(f, slot_int(code_i8(vm, base, &f.pc)))
		case 0x11: // sipush
			frame_push(f, slot_int(code_i16(vm, base, &f.pc)))
		case 0x12: // ldc
			idx := u16(code_u8(vm, base, &f.pc))
			ce := cls.cp[idx]
			frame_push(f, slot_int(ce.int_val))
		case 0x13: // ldc_w
			idx := code_u16(vm, base, &f.pc)
			ce := cls.cp[idx]
			frame_push(f, slot_int(ce.int_val))
		case 0x14: // ldc2_w
			idx := code_u16(vm, base, &f.pc)
			ce := cls.cp[idx]
			frame_push_long(f, ce.long_val)

		// Loads
		case 0x15, 0x19: // iload, aload
			idx := code_u8(vm, base, &f.pc)
			frame_push(f, f.locals[idx])
		case 0x16: // lload
			idx := code_u8(vm, base, &f.pc)
			frame_push(f, f.locals[idx])
			frame_push(f, f.locals[idx + 1])
		case 0x1a..=0x1d: // iload_0..3
			frame_push(f, f.locals[op - 0x1a])
		case 0x1e..=0x21: // lload_0..3
			i := op - 0x1e
			frame_push(f, f.locals[i])
			frame_push(f, f.locals[i + 1])
		case 0x2a..=0x2d: // aload_0..3
			frame_push(f, f.locals[op - 0x2a])
		case 0x2e: // iaload
			idx := frame_pop(f).raw
			aref := frame_pop(f).raw
			if aref == NULL_REF {
				if !throw_builtin(vm, vm.cls_npe, 1, op_pc) do return 0, false
				continue
			}
			obj := &vm.heap.objs[aref]
			if idx < 0 || idx >= obj.length {
				if !throw_builtin(vm, vm.cls_oob_exc, idx, op_pc) do return 0, false
				continue
			}
			frame_push(f, slot_int(vm.heap.int_chunks[obj.arr_off][idx]))
		case 0x32: // aaload
			idx := frame_pop(f).raw
			aref := frame_pop(f).raw
			if aref == NULL_REF {
				if !throw_builtin(vm, vm.cls_npe, 2, op_pc) do return 0, false
				continue
			}
			obj := &vm.heap.objs[aref]
			if idx < 0 || idx >= obj.length {
				if !throw_builtin(vm, vm.cls_oob_exc, idx, op_pc) do return 0, false
				continue
			}
			frame_push(f, slot_ref(vm.heap.ref_chunks[obj.arr_off][idx]))

		// Stores
		case 0x36, 0x3a: // istore, astore
			idx := code_u8(vm, base, &f.pc)
			f.locals[idx] = frame_pop(f)
		case 0x37: // lstore
			idx := code_u8(vm, base, &f.pc)
			hi := frame_pop(f)
			lo := frame_pop(f)
			f.locals[idx] = lo
			f.locals[idx + 1] = hi
		case 0x3b..=0x3e: // istore_0..3
			f.locals[op - 0x3b] = frame_pop(f)
		case 0x3f..=0x42: // lstore_0..3
			i := op - 0x3f
			hi := frame_pop(f)
			lo := frame_pop(f)
			f.locals[i] = lo
			f.locals[i + 1] = hi
		case 0x4b..=0x4e: // astore_0..3
			f.locals[op - 0x4b] = frame_pop(f)
		case 0x4f: // iastore
			val := frame_pop(f).raw
			idx := frame_pop(f).raw
			aref := frame_pop(f).raw
			if aref == NULL_REF {
				if !throw_builtin(vm, vm.cls_npe, 3, op_pc) do return 0, false
				continue
			}
			obj := &vm.heap.objs[aref]
			if idx < 0 || idx >= obj.length {
				if !throw_builtin(vm, vm.cls_oob_exc, idx, op_pc) do return 0, false
				continue
			}
			vm.heap.int_chunks[obj.arr_off][idx] = val
		case 0x53: // aastore
			val := frame_pop(f).raw
			idx := frame_pop(f).raw
			aref := frame_pop(f).raw
			if aref == NULL_REF {
				if !throw_builtin(vm, vm.cls_npe, 4, op_pc) do return 0, false
				continue
			}
			obj := &vm.heap.objs[aref]
			if idx < 0 || idx >= obj.length {
				if !throw_builtin(vm, vm.cls_oob_exc, idx, op_pc) do return 0, false
				continue
			}
			vm.heap.ref_chunks[obj.arr_off][idx] = val

		// Stack ops
		case 0x57: // pop
			_ = frame_pop(f)
		case 0x58: // pop2
			_ = frame_pop(f)
			_ = frame_pop(f)
		case 0x59: // dup
			v := f.stack[f.sp - 1]
			frame_push(f, v)
		case 0x5a: // dup_x1
			v1 := frame_pop(f)
			v2 := frame_pop(f)
			frame_push(f, v1)
			frame_push(f, v2)
			frame_push(f, v1)
		case 0x5c: // dup2
			v1 := f.stack[f.sp - 1]
			v2 := f.stack[f.sp - 2]
			frame_push(f, v2)
			frame_push(f, v1)
		case 0x5f: // swap
			v1 := frame_pop(f)
			v2 := frame_pop(f)
			frame_push(f, v1)
			frame_push(f, v2)

		// Integer & Long arithmetic
		case 0x60: // iadd
			b := frame_pop(f).raw
			a := frame_pop(f).raw
			frame_push(f, slot_int(a + b))
		case 0x61: // ladd
			b := frame_pop_long(f)
			a := frame_pop_long(f)
			frame_push_long(f, a + b)
		case 0x64: // isub
			b := frame_pop(f).raw
			a := frame_pop(f).raw
			frame_push(f, slot_int(a - b))
		case 0x65: // lsub
			b := frame_pop_long(f)
			a := frame_pop_long(f)
			frame_push_long(f, a - b)
		case 0x68: // imul
			b := frame_pop(f).raw
			a := frame_pop(f).raw
			frame_push(f, slot_int(a * b))
		case 0x69: // lmul
			b := frame_pop_long(f)
			a := frame_pop_long(f)
			frame_push_long(f, a * b)
		case 0x6c: // idiv
			b := frame_pop(f).raw
			a := frame_pop(f).raw
			if b == 0 {
				if !throw_builtin(vm, vm.cls_arith_exc, -111, op_pc) do return 0, false
				continue
			}
			if a == min(i32) && b == -1 {
				frame_push(f, slot_int(a))
			} else {
				frame_push(f, slot_int(a / b))
			}
		case 0x70: // irem
			b := frame_pop(f).raw
			a := frame_pop(f).raw
			if b == 0 {
				if !throw_builtin(vm, vm.cls_arith_exc, -222, op_pc) do return 0, false
				continue
			}
			if a == min(i32) && b == -1 {
				frame_push(f, slot_int(0))
			} else {
				frame_push(f, slot_int(a % b))
			}
		case 0x74: // ineg
			frame_push(f, slot_int(-frame_pop(f).raw))
		case 0x75: // lneg
			frame_push_long(f, -frame_pop_long(f))
		case 0x78: // ishl
			s := u32(frame_pop(f).raw) & 31
			a := frame_pop(f).raw
			frame_push(f, slot_int(i32(u32(a) << s)))
		case 0x7a: // ishr
			s := u32(frame_pop(f).raw) & 31
			a := frame_pop(f).raw
			frame_push(f, slot_int(a >> s))
		case 0x7c: // iushr
			s := u32(frame_pop(f).raw) & 31
			a := frame_pop(f).raw
			frame_push(f, slot_int(i32(u32(a) >> s)))
		case 0x7e: // iand
			b := frame_pop(f).raw
			a := frame_pop(f).raw
			frame_push(f, slot_int(a & b))
		case 0x80: // ior
			b := frame_pop(f).raw
			a := frame_pop(f).raw
			frame_push(f, slot_int(a | b))
		case 0x82: // ixor
			b := frame_pop(f).raw
			a := frame_pop(f).raw
			frame_push(f, slot_int(a ~ b))
		case 0x83: // lxor
			b := frame_pop_long(f)
			a := frame_pop_long(f)
			frame_push_long(f, a ~ b)
		case 0x84: // iinc
			idx := code_u8(vm, base, &f.pc)
			delta := code_i8(vm, base, &f.pc)
			f.locals[idx].raw += delta
		case 0x85: // i2l
			frame_push_long(f, i64(frame_pop(f).raw))
		case 0x88: // l2i
			frame_push(f, slot_int(i32(frame_pop_long(f))))
		case 0x94: // lcmp
			b := frame_pop_long(f)
			a := frame_pop_long(f)
			if a > b {
				frame_push(f, slot_int(1))
			} else if a < b {
				frame_push(f, slot_int(-1))
			} else {
				frame_push(f, slot_int(0))
			}

		// Conditional branches
		case 0x99: // ifeq
			off := code_i16(vm, base, &f.pc)
			if frame_pop(f).raw == 0 do f.pc = u32(i32(op_pc) + off)
		case 0x9a: // ifne
			off := code_i16(vm, base, &f.pc)
			if frame_pop(f).raw != 0 do f.pc = u32(i32(op_pc) + off)
		case 0x9b: // iflt
			off := code_i16(vm, base, &f.pc)
			if frame_pop(f).raw < 0 do f.pc = u32(i32(op_pc) + off)
		case 0x9c: // ifge
			off := code_i16(vm, base, &f.pc)
			if frame_pop(f).raw >= 0 do f.pc = u32(i32(op_pc) + off)
		case 0x9d: // ifgt
			off := code_i16(vm, base, &f.pc)
			if frame_pop(f).raw > 0 do f.pc = u32(i32(op_pc) + off)
		case 0x9e: // ifle
			off := code_i16(vm, base, &f.pc)
			if frame_pop(f).raw <= 0 do f.pc = u32(i32(op_pc) + off)
		case 0x9f: // if_icmpeq
			off := code_i16(vm, base, &f.pc)
			b := frame_pop(f).raw; a := frame_pop(f).raw
			if a == b do f.pc = u32(i32(op_pc) + off)
		case 0xa0: // if_icmpne
			off := code_i16(vm, base, &f.pc)
			b := frame_pop(f).raw; a := frame_pop(f).raw
			if a != b do f.pc = u32(i32(op_pc) + off)
		case 0xa1: // if_icmplt
			off := code_i16(vm, base, &f.pc)
			b := frame_pop(f).raw; a := frame_pop(f).raw
			if a < b do f.pc = u32(i32(op_pc) + off)
		case 0xa2: // if_icmpge
			off := code_i16(vm, base, &f.pc)
			b := frame_pop(f).raw; a := frame_pop(f).raw
			if a >= b do f.pc = u32(i32(op_pc) + off)
		case 0xa3: // if_icmpgt
			off := code_i16(vm, base, &f.pc)
			b := frame_pop(f).raw; a := frame_pop(f).raw
			if a > b do f.pc = u32(i32(op_pc) + off)
		case 0xa4: // if_icmple
			off := code_i16(vm, base, &f.pc)
			b := frame_pop(f).raw; a := frame_pop(f).raw
			if a <= b do f.pc = u32(i32(op_pc) + off)
		case 0xa5: // if_acmpeq
			off := code_i16(vm, base, &f.pc)
			b := frame_pop(f).raw; a := frame_pop(f).raw
			if a == b do f.pc = u32(i32(op_pc) + off)
		case 0xa6: // if_acmpne
			off := code_i16(vm, base, &f.pc)
			b := frame_pop(f).raw; a := frame_pop(f).raw
			if a != b do f.pc = u32(i32(op_pc) + off)
		case 0xa7: // goto
			off := code_i16(vm, base, &f.pc)
			f.pc = u32(i32(op_pc) + off)
		case 0xaa: // tableswitch
			pad := (4 - (f.pc & 3)) & 3
			aligned := f.pc + pad
			def_off := code_i32_at(vm, base, aligned)
			low := code_i32_at(vm, base, aligned + 4)
			high := code_i32_at(vm, base, aligned + 8)
			key := frame_pop(f).raw
			if key < low || key > high {
				f.pc = u32(i32(op_pc) + def_off)
			} else {
				jump_off := code_i32_at(vm, base, aligned + 12 + u32(key - low) * 4)
				f.pc = u32(i32(op_pc) + jump_off)
			}
		case 0xc6: // ifnull
			off := code_i16(vm, base, &f.pc)
			if frame_pop(f).raw == NULL_REF do f.pc = u32(i32(op_pc) + off)
		case 0xc7: // ifnonnull
			off := code_i16(vm, base, &f.pc)
			if frame_pop(f).raw != NULL_REF do f.pc = u32(i32(op_pc) + off)

		// Returns
		case 0xac, 0xb0: // ireturn, areturn
			v := frame_pop(f)
			vm.frame_count -= 1
			if vm.frame_count == 0 {
				ret_val = i64(v.raw)
			} else {
				frame_push(&vm.frames[vm.frame_count - 1], v)
			}
		case 0xad: // lreturn
			v := frame_pop_long(f)
			vm.frame_count -= 1
			if vm.frame_count == 0 {
				ret_val = v
			} else {
				frame_push_long(&vm.frames[vm.frame_count - 1], v)
			}
		case 0xb1: // return (void)
			vm.frame_count -= 1

		// Field access
		case 0xb2: // getstatic
			idx := code_u16(vm, base, &f.pc)
			tcid, off, ok := resolve_fieldref(vm, f.class_id, idx, true)
			if !ok { vm.fault = true; return 0, false }
			frame_push(f, vm.classes[tcid].statics[off])
		case 0xb3: // putstatic
			idx := code_u16(vm, base, &f.pc)
			tcid, off, ok := resolve_fieldref(vm, f.class_id, idx, true)
			if !ok { vm.fault = true; return 0, false }
			vm.classes[tcid].statics[off] = frame_pop(f)
		case 0xb4: // getfield
			idx := code_u16(vm, base, &f.pc)
			_, off, ok := resolve_fieldref(vm, f.class_id, idx, false)
			if !ok { vm.fault = true; return 0, false }
			ref := frame_pop(f).raw
			if ref == NULL_REF {
				if !throw_builtin(vm, vm.cls_npe, 5, op_pc) do return 0, false
				continue
			}
			frame_push(f, vm.heap.objs[ref].fields[off])
		case 0xb5: // putfield
			idx := code_u16(vm, base, &f.pc)
			_, off, ok := resolve_fieldref(vm, f.class_id, idx, false)
			if !ok { vm.fault = true; return 0, false }
			val := frame_pop(f)
			ref := frame_pop(f).raw
			if ref == NULL_REF {
				if !throw_builtin(vm, vm.cls_npe, 6, op_pc) do return 0, false
				continue
			}
			vm.heap.objs[ref].fields[off] = val

		// Method invocations
		case 0xb6: // invokevirtual (polymorphic vtable dispatch!)
			idx := code_u16(vm, base, &f.pc)
			_, _, arg_slots, vslot, ok := resolve_methodref(vm, f.class_id, idx)
			if !ok || vslot < 0 { vm.fault = true; return 0, false }
			recv := f.stack[f.sp - arg_slots - 1].raw
			if recv == NULL_REF {
				if !throw_builtin(vm, vm.cls_npe, 7, op_pc) do return 0, false
				continue
			}
			dyn_cid := vm.heap.objs[recv].class_id
			ve := vm.classes[dyn_cid].vtable[vslot]
			vm.vtable_calls += 1
			if !push_call_frame(vm, ve.class_id, ve.meth_idx, arg_slots + 1) do return 0, false
		case 0xb7: // invokespecial (constructors / super calls)
			idx := code_u16(vm, base, &f.pc)
			tcid, tmidx, arg_slots, _, ok := resolve_methodref(vm, f.class_id, idx)
			if !ok { vm.fault = true; return 0, false }
			recv := f.stack[f.sp - arg_slots - 1].raw
			if recv == NULL_REF {
				if !throw_builtin(vm, vm.cls_npe, 8, op_pc) do return 0, false
				continue
			}
			if !push_call_frame(vm, tcid, tmidx, arg_slots + 1) do return 0, false
		case 0xb8: // invokestatic
			idx := code_u16(vm, base, &f.pc)
			tcid, tmidx, arg_slots, _, ok := resolve_methodref(vm, f.class_id, idx)
			if !ok { vm.fault = true; return 0, false }
			if !push_call_frame(vm, tcid, tmidx, arg_slots) do return 0, false

		// Object & Array allocation, exceptions, RTTI
		case 0xbb: // new
			idx := code_u16(vm, base, &f.pc)
			tcid := resolve_cp_class(vm, f.class_id, idx)
			if tcid < 0 { vm.fault = true; return 0, false }
			ref := heap_new_instance(vm, tcid)
			if ref == NULL_REF { vm.fault = true; return 0, false }
			frame_push(f, slot_ref(ref))
		case 0xbc: // newarray
			_ = code_u8(vm, base, &f.pc) // atype (T_INT = 10)
			cnt := frame_pop(f).raw
			ref := heap_new_int_array(vm, cnt)
			if ref == NULL_REF { vm.fault = true; return 0, false }
			frame_push(f, slot_ref(ref))
		case 0xbd: // anewarray
			idx := code_u16(vm, base, &f.pc)
			tcid := resolve_cp_class(vm, f.class_id, idx)
			cnt := frame_pop(f).raw
			ref := heap_new_ref_array(vm, tcid, cnt)
			if ref == NULL_REF { vm.fault = true; return 0, false }
			frame_push(f, slot_ref(ref))
		case 0xbe: // arraylength
			aref := frame_pop(f).raw
			if aref == NULL_REF {
				if !throw_builtin(vm, vm.cls_npe, 9, op_pc) do return 0, false
				continue
			}
			frame_push(f, slot_int(vm.heap.objs[aref].length))
		case 0xbf: // athrow
			exc_ref := frame_pop(f).raw
			if exc_ref == NULL_REF {
				if !throw_builtin(vm, vm.cls_npe, 10, op_pc) do return 0, false
			} else {
				if !throw_exception_ref(vm, exc_ref, op_pc) do return 0, false
			}
		case 0xc0: // checkcast
			idx := code_u16(vm, base, &f.pc)
			tcid := resolve_cp_class(vm, f.class_id, idx)
			ref := f.stack[f.sp - 1].raw
			if ref != NULL_REF {
				obj := &vm.heap.objs[ref]
				if obj.kind != .Instance || !is_subclass(vm, obj.class_id, tcid) {
					if !throw_builtin(vm, vm.cls_cce_exc, tcid, op_pc) do return 0, false
					continue
				}
			}
		case 0xc1: // instanceof
			idx := code_u16(vm, base, &f.pc)
			tcid := resolve_cp_class(vm, f.class_id, idx)
			ref := frame_pop(f).raw
			if ref == NULL_REF {
				frame_push(f, slot_int(0))
			} else {
				obj := &vm.heap.objs[ref]
				ok_inst := obj.kind == .Instance && is_subclass(vm, obj.class_id, tcid)
				frame_push(f, slot_int(ok_inst ? 1 : 0))
			}

		case:
			vm.fault = true
			return 0, false
		}
	}

	return ret_val, !vm.fault
}
