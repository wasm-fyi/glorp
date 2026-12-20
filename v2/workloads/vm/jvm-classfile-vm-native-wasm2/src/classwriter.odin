package main

// Binary JVM .class file assembler/emitter so all workloads are parsed from genuine 0xCAFEBABE classfiles.

MAX_CW_BYTES   :: 4096
MAX_CW_CP      :: 96
MAX_CW_CODE    :: 1024
MAX_CW_FIELDS  :: 12
MAX_CW_METHODS :: 12

CW_CP_Item :: struct {
	tag:  CP_Tag,
	str:  string,
	ival: i32,
	lval: i64,
	idx1: u16,
	idx2: u16,
}

CW_Field :: struct {
	flags:    u16,
	name_idx: u16,
	desc_idx: u16,
}

CW_Method :: struct {
	flags:      u16,
	name_idx:   u16,
	desc_idx:   u16,
	has_code:   bool,
	max_stack:  u16,
	max_locals: u16,
	code_len:   u32,
	code:       [MAX_CW_CODE]u8,
	exc_count:  u16,
	exc_table:  [MAX_EXC_ENTRIES]Exception_Entry,
}

Class_Writer :: struct {
	cp_count:    u16, // next index (starts at 1)
	cp:          [MAX_CW_CP]CW_CP_Item,
	flags:       u16,
	this_cp:     u16,
	super_cp:    u16,
	field_count: u16,
	fields:      [MAX_CW_FIELDS]CW_Field,
	meth_count:  u16,
	methods:     [MAX_CW_METHODS]CW_Method,
	code_attr_utf: u16,
}

Code_Buf :: struct {
	buf:       [MAX_CW_CODE]u8,
	len:       u32,
	exc_count: u16,
	exc_table: [MAX_EXC_ENTRIES]Exception_Entry,
}

cw_init :: proc "contextless" (w: ^Class_Writer, flags: u16, this_name: string, super_name: string) {
	w.cp_count = 1
	w.flags = flags
	w.field_count = 0
	w.meth_count = 0
	w.code_attr_utf = cw_utf8(w, "Code")
	w.this_cp = cw_class(w, this_name)
	if len(super_name) > 0 {
		w.super_cp = cw_class(w, super_name)
	} else {
		w.super_cp = 0
	}
}

cw_utf8 :: proc "contextless" (w: ^Class_Writer, s: string) -> u16 {
	for i in 1..<int(w.cp_count) {
		if w.cp[i].tag == .Utf8 && w.cp[i].str == s do return u16(i)
	}
	idx := w.cp_count
	w.cp[idx] = CW_CP_Item{tag = .Utf8, str = s}
	w.cp_count += 1
	return idx
}

cw_int :: proc "contextless" (w: ^Class_Writer, v: i32) -> u16 {
	idx := w.cp_count
	w.cp[idx] = CW_CP_Item{tag = .Integer, ival = v}
	w.cp_count += 1
	return idx
}

cw_long :: proc "contextless" (w: ^Class_Writer, v: i64) -> u16 {
	idx := w.cp_count
	w.cp[idx] = CW_CP_Item{tag = .Long, lval = v}
	w.cp_count += 2 // occupies 2 slots in JVM constant pool!
	return idx
}

cw_class :: proc "contextless" (w: ^Class_Writer, name: string) -> u16 {
	u := cw_utf8(w, name)
	for i in 1..<int(w.cp_count) {
		if w.cp[i].tag == .Class && w.cp[i].idx1 == u do return u16(i)
	}
	idx := w.cp_count
	w.cp[idx] = CW_CP_Item{tag = .Class, idx1 = u}
	w.cp_count += 1
	return idx
}

cw_nat :: proc "contextless" (w: ^Class_Writer, name, desc: string) -> u16 {
	n := cw_utf8(w, name)
	d := cw_utf8(w, desc)
	for i in 1..<int(w.cp_count) {
		if w.cp[i].tag == .NameAndType && w.cp[i].idx1 == n && w.cp[i].idx2 == d do return u16(i)
	}
	idx := w.cp_count
	w.cp[idx] = CW_CP_Item{tag = .NameAndType, idx1 = n, idx2 = d}
	w.cp_count += 1
	return idx
}

cw_fieldref :: proc "contextless" (w: ^Class_Writer, cls, name, desc: string) -> u16 {
	c := cw_class(w, cls)
	nat := cw_nat(w, name, desc)
	idx := w.cp_count
	w.cp[idx] = CW_CP_Item{tag = .Fieldref, idx1 = c, idx2 = nat}
	w.cp_count += 1
	return idx
}

cw_methodref :: proc "contextless" (w: ^Class_Writer, cls, name, desc: string) -> u16 {
	c := cw_class(w, cls)
	nat := cw_nat(w, name, desc)
	idx := w.cp_count
	w.cp[idx] = CW_CP_Item{tag = .Methodref, idx1 = c, idx2 = nat}
	w.cp_count += 1
	return idx
}

cw_add_field :: proc "contextless" (w: ^Class_Writer, flags: u16, name, desc: string) {
	f := &w.fields[w.field_count]
	f.flags = flags
	f.name_idx = cw_utf8(w, name)
	f.desc_idx = cw_utf8(w, desc)
	w.field_count += 1
}

cw_add_method :: proc "contextless" (w: ^Class_Writer, flags: u16, name, desc: string, max_stack, max_locals: u16, cb: ^Code_Buf) {
	m := &w.methods[w.meth_count]
	m.flags = flags
	m.name_idx = cw_utf8(w, name)
	m.desc_idx = cw_utf8(w, desc)
	if cb != nil {
		m.has_code = true
		m.max_stack = max_stack
		m.max_locals = max_locals
		m.code_len = cb.len
		for i in 0..<int(cb.len) {
			m.code[i] = cb.buf[i]
		}
		m.exc_count = cb.exc_count
		for i in 0..<int(cb.exc_count) {
			m.exc_table[i] = cb.exc_table[i]
		}
	} else {
		m.has_code = false
	}
	w.meth_count += 1
}

// Bytecode emission helpers
cb_u8 :: proc "contextless" (cb: ^Code_Buf, b: u8) {
	cb.buf[cb.len] = b
	cb.len += 1
}

cb_u16 :: proc "contextless" (cb: ^Code_Buf, v: u16) {
	cb_u8(cb, u8(v >> 8))
	cb_u8(cb, u8(v & 0xff))
}

cb_i32 :: proc "contextless" (cb: ^Code_Buf, v: i32) {
	u := u32(v)
	cb_u8(cb, u8(u >> 24))
	cb_u8(cb, u8((u >> 16) & 0xff))
	cb_u8(cb, u8((u >> 8) & 0xff))
	cb_u8(cb, u8(u & 0xff))
}

cb_op_u16 :: proc "contextless" (cb: ^Code_Buf, op: u8, idx: u16) {
	cb_u8(cb, op)
	cb_u16(cb, idx)
}

// Emits a branch opcode with placeholder i16 offset and returns opcode PC for cb_patch_branch.
cb_branch :: proc "contextless" (cb: ^Code_Buf, op: u8) -> u32 {
	op_pc := cb.len
	cb_u8(cb, op)
	cb_u16(cb, 0)
	return op_pc
}

cb_patch_branch :: proc "contextless" (cb: ^Code_Buf, op_pc: u32, target_pc: u32) {
	off := i16(i32(target_pc) - i32(op_pc))
	u := u16(off)
	cb.buf[op_pc + 1] = u8(u >> 8)
	cb.buf[op_pc + 2] = u8(u & 0xff)
}

cb_add_exc :: proc "contextless" (cb: ^Code_Buf, start_pc, end_pc, handler_pc: u32, catch_cp: u16) {
	cb.exc_table[cb.exc_count] = Exception_Entry{
		start_pc   = u16(start_pc),
		end_pc     = u16(end_pc),
		handler_pc = u16(handler_pc),
		catch_type = catch_cp,
	}
	cb.exc_count += 1
}

// Serialize Class_Writer to real binary 0xCAFEBABE .class bytes
Out_Buf :: struct {
	data: [MAX_CW_BYTES]u8,
	pos:  int,
}

ob_u8 :: proc "contextless" (o: ^Out_Buf, v: u8) {
	o.data[o.pos] = v
	o.pos += 1
}

ob_u16 :: proc "contextless" (o: ^Out_Buf, v: u16) {
	ob_u8(o, u8(v >> 8))
	ob_u8(o, u8(v & 0xff))
}

ob_u32 :: proc "contextless" (o: ^Out_Buf, v: u32) {
	ob_u8(o, u8(v >> 24))
	ob_u8(o, u8((v >> 16) & 0xff))
	ob_u8(o, u8((v >> 8) & 0xff))
	ob_u8(o, u8(v & 0xff))
}

ob_u64 :: proc "contextless" (o: ^Out_Buf, v: u64) {
	ob_u32(o, u32(v >> 32))
	ob_u32(o, u32(v & 0xffffffff))
}

cw_serialize :: proc "contextless" (w: ^Class_Writer, o: ^Out_Buf) -> []u8 {
	o.pos = 0
	ob_u32(o, JVM_MAGIC)
	ob_u16(o, 0)  // minor
	ob_u16(o, 52) // major (Java 8)
	ob_u16(o, w.cp_count)

	i := 1
	for i < int(w.cp_count) {
		e := w.cp[i]
		ob_u8(o, u8(e.tag))
		#partial switch e.tag {
		case .Utf8:
			ob_u16(o, u16(len(e.str)))
			for j in 0..<len(e.str) {
				ob_u8(o, e.str[j])
			}
		case .Integer, .Float:
			ob_u32(o, u32(e.ival))
		case .Long, .Double:
			ob_u64(o, u64(e.lval))
			i += 1
		case .Class, .String:
			ob_u16(o, e.idx1)
		case .Fieldref, .Methodref, .InterfaceMethodref, .NameAndType:
			ob_u16(o, e.idx1)
			ob_u16(o, e.idx2)
		}
		i += 1
	}

	ob_u16(o, w.flags)
	ob_u16(o, w.this_cp)
	ob_u16(o, w.super_cp)
	ob_u16(o, 0) // interfaces_count

	// Fields
	ob_u16(o, w.field_count)
	for f in 0..<int(w.field_count) {
		fl := w.fields[f]
		ob_u16(o, fl.flags)
		ob_u16(o, fl.name_idx)
		ob_u16(o, fl.desc_idx)
		ob_u16(o, 0) // attributes_count
	}

	// Methods
	ob_u16(o, w.meth_count)
	for m in 0..<int(w.meth_count) {
		me := &w.methods[m]
		ob_u16(o, me.flags)
		ob_u16(o, me.name_idx)
		ob_u16(o, me.desc_idx)
		if me.has_code {
			ob_u16(o, 1) // 1 attribute: Code
			ob_u16(o, w.code_attr_utf)
			attr_len := u32(2 + 2 + 4 + me.code_len + 2 + u32(me.exc_count) * 8 + 2)
			ob_u32(o, attr_len)
			ob_u16(o, me.max_stack)
			ob_u16(o, me.max_locals)
			ob_u32(o, me.code_len)
			for b in 0..<int(me.code_len) {
				ob_u8(o, me.code[b])
			}
			ob_u16(o, me.exc_count)
			for e in 0..<int(me.exc_count) {
				ex := me.exc_table[e]
				ob_u16(o, ex.start_pc)
				ob_u16(o, ex.end_pc)
				ob_u16(o, ex.handler_pc)
				ob_u16(o, ex.catch_type)
			}
			ob_u16(o, 0) // code sub-attributes
		} else {
			ob_u16(o, 0)
		}
	}

	ob_u16(o, 0) // class attributes
	return o.data[:o.pos]
}
