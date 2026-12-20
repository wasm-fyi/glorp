package main

// JVM ClassFile binary format definitions & parser (JVM Spec Chapter 4).

JVM_MAGIC :: u32(0xCAFEBABE)

CP_Tag :: enum u8 {
	Unused             = 0,
	Utf8               = 1,
	Integer            = 3,
	Float              = 4,
	Long               = 5,
	Double             = 6,
	Class              = 7,
	String             = 8,
	Fieldref           = 9,
	Methodref          = 10,
	InterfaceMethodref = 11,
	NameAndType        = 12,
}

ACC_PUBLIC   :: u16(0x0001)
ACC_STATIC   :: u16(0x0008)
ACC_ABSTRACT :: u16(0x0400)

MAX_CLASSES      :: 20
MAX_CP_ENTRIES   :: 128
MAX_FIELDS       :: 16
MAX_METHODS      :: 16
MAX_EXC_ENTRIES  :: 16
MAX_VTABLE_SLOTS :: 24
MAX_STATIC_SLOTS :: 16
MAX_UTF8_POOL    :: 16384
MAX_CODE_POOL    :: 16384

CP_Entry :: struct {
	tag:      CP_Tag,
	int_val:  i32,
	long_val: i64,
	idx1:     u16, // class_index / name_index / string_index / utf8 offset
	idx2:     u16, // name_and_type_index / descriptor_index / utf8 length
}

Field_Info :: struct {
	access_flags: u16,
	name_idx:     u16,
	desc_idx:     u16,
	slot_offset:  i32, // computed by linker (instance or static)
}

Exception_Entry :: struct {
	start_pc:   u16,
	end_pc:     u16,
	handler_pc: u16,
	catch_type: u16, // CP Class index (0 = catch all)
}

Method_Info :: struct {
	access_flags: u16,
	name_idx:     u16,
	desc_idx:     u16,
	arg_slots:    i32, // parameter slot count (excluding 'this' for non-static)
	has_code:     bool,
	max_stack:    u16,
	max_locals:   u16,
	code_offset:  u32,
	code_len:     u32,
	exc_count:    u16,
	exc_table:    [MAX_EXC_ENTRIES]Exception_Entry,
	vtable_slot:  i32,
}

VTable_Entry :: struct {
	name_off: u16,
	name_len: u16,
	desc_off: u16,
	desc_len: u16,
	class_id: i32,
	meth_idx: i32,
}

Class_Meta :: struct {
	loaded:          bool,
	minor_ver:       u16,
	major_ver:       u16,
	access_flags:    u16,
	this_class_cp:   u16,
	super_class_cp:  u16,
	super_id:        i32, // -1 for Object
	cp_count:        u16,
	cp:              [MAX_CP_ENTRIES]CP_Entry,
	field_count:     u16,
	fields:          [MAX_FIELDS]Field_Info,
	inst_field_cnt:  i32, // total including superclass fields
	static_count:    i32,
	statics:         [MAX_STATIC_SLOTS]Slot,
	method_count:    u16,
	methods:         [MAX_METHODS]Method_Info,
	vtable_count:    i32,
	vtable:          [MAX_VTABLE_SLOTS]VTable_Entry,
}

Byte_Reader :: struct {
	data: []u8,
	pos:  int,
	err:  bool,
}

br_u8 :: proc "contextless" (r: ^Byte_Reader) -> u8 {
	if r.pos >= len(r.data) {
		r.err = true
		return 0
	}
	v := r.data[r.pos]
	r.pos += 1
	return v
}

br_u16 :: proc "contextless" (r: ^Byte_Reader) -> u16 {
	hi := u16(br_u8(r))
	lo := u16(br_u8(r))
	return (hi << 8) | lo
}

br_u32 :: proc "contextless" (r: ^Byte_Reader) -> u32 {
	b0 := u32(br_u8(r))
	b1 := u32(br_u8(r))
	b2 := u32(br_u8(r))
	b3 := u32(br_u8(r))
	return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
}

br_u64 :: proc "contextless" (r: ^Byte_Reader) -> u64 {
	hi := u64(br_u32(r))
	lo := u64(br_u32(r))
	return (hi << 32) | lo
}

utf8_eq_bytes :: proc "contextless" (pool: []u8, off: u16, length: u16, s: string) -> bool {
	if int(length) != len(s) do return false
	for i in 0..<int(length) {
		if pool[int(off) + i] != s[i] do return false
	}
	return true
}

utf8_eq_pool :: proc "contextless" (pool: []u8, off1, len1, off2, len2: u16) -> bool {
	if len1 != len2 do return false
	for i in 0..<int(len1) {
		if pool[int(off1) + i] != pool[int(off2) + i] do return false
	}
	return true
}

count_method_arg_slots :: proc "contextless" (pool: []u8, desc_off: u16, desc_len: u16) -> i32 {
	if desc_len < 2 || pool[int(desc_off)] != '(' do return 0
	slots: i32 = 0
	i := 1
	n := int(desc_len)
	for i < n && pool[int(desc_off) + i] != ')' {
		c := pool[int(desc_off) + i]
		if c == 'J' || c == 'D' {
			slots += 2
			i += 1
		} else if c == 'L' {
			slots += 1
			for i < n && pool[int(desc_off) + i] != ';' {
				i += 1
			}
			i += 1
		} else if c == '[' {
			slots += 1
			for i < n && pool[int(desc_off) + i] == '[' {
				i += 1
			}
			if i < n && pool[int(desc_off) + i] == 'L' {
				for i < n && pool[int(desc_off) + i] != ';' {
					i += 1
				}
			}
			i += 1
		} else {
			slots += 1
			i += 1
		}
	}
	return slots
}

parse_classfile :: proc "contextless" (vm: ^JVM, bytes: []u8) -> (i32, bool) {
	if vm.class_count >= MAX_CLASSES do return -1, false
	r := Byte_Reader{data = bytes, pos = 0, err = false}

	magic := br_u32(&r)
	if r.err || magic != JVM_MAGIC do return -1, false

	cid := vm.class_count
	cls := &vm.classes[cid]
	cls^ = {}
	cls.super_id = -1

	cls.minor_ver = br_u16(&r)
	cls.major_ver = br_u16(&r)
	cp_count := br_u16(&r)
	if r.err || int(cp_count) > MAX_CP_ENTRIES do return -1, false
	cls.cp_count = cp_count

	// Constant pool is 1-indexed!
	idx := 1
	for idx < int(cp_count) {
		tag := CP_Tag(br_u8(&r))
		if r.err do return -1, false
		e := &cls.cp[idx]
		e.tag = tag

		#partial switch tag {
		case .Utf8:
			slen := br_u16(&r)
			if r.err || int(vm.utf8_used) + int(slen) > MAX_UTF8_POOL do return -1, false
			off := u16(vm.utf8_used)
			for j in 0..<int(slen) {
				vm.utf8_pool[int(off) + j] = br_u8(&r)
			}
			vm.utf8_used += u32(slen)
			e.idx1 = off
			e.idx2 = slen
		case .Integer, .Float:
			e.int_val = i32(br_u32(&r))
		case .Long, .Double:
			e.long_val = i64(br_u64(&r))
			idx += 1 // Long & Double consume TWO constant pool entries per JVM spec!
		case .Class, .String:
			e.idx1 = br_u16(&r)
		case .Fieldref, .Methodref, .InterfaceMethodref, .NameAndType:
			e.idx1 = br_u16(&r)
			e.idx2 = br_u16(&r)
		case:
			return -1, false
		}
		if r.err do return -1, false
		idx += 1
	}

	cls.access_flags = br_u16(&r)
	cls.this_class_cp = br_u16(&r)
	cls.super_class_cp = br_u16(&r)

	iface_count := br_u16(&r)
	for _ in 0..<int(iface_count) {
		_ = br_u16(&r)
	}

	// Fields
	fcnt := br_u16(&r)
	if int(fcnt) > MAX_FIELDS do return -1, false
	cls.field_count = fcnt
	for i in 0..<int(fcnt) {
		f := &cls.fields[i]
		f.access_flags = br_u16(&r)
		f.name_idx = br_u16(&r)
		f.desc_idx = br_u16(&r)
		acnt := br_u16(&r)
		for _ in 0..<int(acnt) {
			_ = br_u16(&r)
			alen := br_u32(&r)
			r.pos += int(alen)
		}
	}
	if r.err do return -1, false

	// Methods
	mcnt := br_u16(&r)
	if int(mcnt) > MAX_METHODS do return -1, false
	cls.method_count = mcnt
	for i in 0..<int(mcnt) {
		m := &cls.methods[i]
		m.access_flags = br_u16(&r)
		m.name_idx = br_u16(&r)
		m.desc_idx = br_u16(&r)
		m.vtable_slot = -1
		dcp := cls.cp[m.desc_idx]
		m.arg_slots = count_method_arg_slots(vm.utf8_pool[:], dcp.idx1, dcp.idx2)

		acnt := br_u16(&r)
		for _ in 0..<int(acnt) {
			aname := br_u16(&r)
			alen := br_u32(&r)
			astart := r.pos
			ncp := cls.cp[aname]
			if ncp.tag == .Utf8 && utf8_eq_bytes(vm.utf8_pool[:], ncp.idx1, ncp.idx2, "Code") {
				m.has_code = true
				m.max_stack = br_u16(&r)
				m.max_locals = br_u16(&r)
				clen := br_u32(&r)
				if vm.code_used + clen > MAX_CODE_POOL do return -1, false
				m.code_offset = vm.code_used
				m.code_len = clen
				for j in 0..<int(clen) {
					vm.code_pool[int(vm.code_used) + j] = br_u8(&r)
				}
				vm.code_used += clen
				ecnt := br_u16(&r)
				if int(ecnt) > MAX_EXC_ENTRIES do return -1, false
				m.exc_count = ecnt
				for j in 0..<int(ecnt) {
					m.exc_table[j] = Exception_Entry{
						start_pc   = br_u16(&r),
						end_pc     = br_u16(&r),
						handler_pc = br_u16(&r),
						catch_type = br_u16(&r),
					}
				}
				// Skip sub-attributes of Code
				r.pos = astart + int(alen)
			} else {
				r.pos = astart + int(alen)
			}
		}
	}

	// Class attributes
	cattr := br_u16(&r)
	for _ in 0..<int(cattr) {
		_ = br_u16(&r)
		alen := br_u32(&r)
		r.pos += int(alen)
	}
	if r.err do return -1, false

	cls.loaded = true
	vm.class_count += 1
	return cid, true
}
