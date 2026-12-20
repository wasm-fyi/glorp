package main

// Class Linker, Inheritance Hierarchy, Field Layout, and Vtable Dispatch Builder.

class_name_span :: proc "contextless" (vm: ^JVM, cid: i32) -> (u16, u16) {
	cls := &vm.classes[cid]
	c_entry := cls.cp[cls.this_class_cp]
	u_entry := cls.cp[c_entry.idx1]
	return u_entry.idx1, u_entry.idx2
}

find_class_by_utf8 :: proc "contextless" (vm: ^JVM, off: u16, length: u16) -> i32 {
	for i in 0..<int(vm.class_count) {
		noff, nlen := class_name_span(vm, i32(i))
		if utf8_eq_pool(vm.utf8_pool[:], noff, nlen, off, length) {
			return i32(i)
		}
	}
	return -1
}

find_class_by_name :: proc "contextless" (vm: ^JVM, name: string) -> i32 {
	for i in 0..<int(vm.class_count) {
		noff, nlen := class_name_span(vm, i32(i))
		if utf8_eq_bytes(vm.utf8_pool[:], noff, nlen, name) {
			return i32(i)
		}
	}
	return -1
}

resolve_cp_class :: proc "contextless" (vm: ^JVM, cur_cid: i32, cp_idx: u16) -> i32 {
	cls := &vm.classes[cur_cid]
	ce := cls.cp[cp_idx]
	if ce.tag != .Class do return -1
	ue := cls.cp[ce.idx1]
	return find_class_by_utf8(vm, ue.idx1, ue.idx2)
}

is_subclass :: proc "contextless" (vm: ^JVM, sub_cid: i32, super_cid: i32) -> bool {
	if sub_cid < 0 || super_cid < 0 do return false
	cur := sub_cid
	for cur >= 0 {
		if cur == super_cid do return true
		cur = vm.classes[cur].super_id
	}
	return false
}

// Link all loaded classes in topological (superclass-first) order.
link_all_classes :: proc "contextless" (vm: ^JVM) -> bool {
	// 1. Resolve super_id for every class
	for i in 0..<int(vm.class_count) {
		cls := &vm.classes[i]
		if cls.super_class_cp == 0 {
			cls.super_id = -1
		} else {
			sid := resolve_cp_class(vm, i32(i), cls.super_class_cp)
			if sid < 0 do return false
			cls.super_id = sid
		}
	}

	// 2. Build field offsets & vtables iteratively (guaranteed DAG)
	linked: [MAX_CLASSES]bool
	remaining := int(vm.class_count)
	for pass := 0; pass < MAX_CLASSES && remaining > 0; pass += 1 {
		for i in 0..<int(vm.class_count) {
			if linked[i] do continue
			cls := &vm.classes[i]
			if cls.super_id >= 0 && !linked[cls.super_id] do continue

			// Copy superclass field count & vtable
			if cls.super_id >= 0 {
				sup := &vm.classes[cls.super_id]
				cls.inst_field_cnt = sup.inst_field_cnt
				cls.vtable_count = sup.vtable_count
				for v in 0..<int(sup.vtable_count) {
					cls.vtable[v] = sup.vtable[v]
				}
			} else {
				cls.inst_field_cnt = 0
				cls.vtable_count = 0
			}

			// Assign offsets to declared fields
			cls.static_count = 0
			for f in 0..<int(cls.field_count) {
				fld := &cls.fields[f]
				if (fld.access_flags & ACC_STATIC) != 0 {
					fld.slot_offset = cls.static_count
					cls.static_count += 1
				} else {
					fld.slot_offset = cls.inst_field_cnt
					cls.inst_field_cnt += 1
				}
			}

			// Populate / override vtable slots for non-static, non-<init> methods
			for m in 0..<int(cls.method_count) {
				meth := &cls.methods[m]
				if (meth.access_flags & ACC_STATIC) != 0 do continue
				ne := cls.cp[meth.name_idx]
				de := cls.cp[meth.desc_idx]
				if utf8_eq_bytes(vm.utf8_pool[:], ne.idx1, ne.idx2, "<init>") do continue

				found_slot: i32 = -1
				for v in 0..<int(cls.vtable_count) {
					ve := &cls.vtable[v]
					if utf8_eq_pool(vm.utf8_pool[:], ve.name_off, ve.name_len, ne.idx1, ne.idx2) &&
					   utf8_eq_pool(vm.utf8_pool[:], ve.desc_off, ve.desc_len, de.idx1, de.idx2) {
						found_slot = i32(v)
						break
					}
				}
				if found_slot >= 0 {
					cls.vtable[found_slot].class_id = i32(i)
					cls.vtable[found_slot].meth_idx = i32(m)
					meth.vtable_slot = found_slot
				} else if int(cls.vtable_count) < MAX_VTABLE_SLOTS {
					slot := cls.vtable_count
					cls.vtable[slot] = VTable_Entry{
						name_off = ne.idx1,
						name_len = ne.idx2,
						desc_off = de.idx1,
						desc_len = de.idx2,
						class_id = i32(i),
						meth_idx = i32(m),
					}
					cls.vtable_count += 1
					meth.vtable_slot = slot
				}
			}

			linked[i] = true
			remaining -= 1
		}
	}

	// Cache well-known exception class IDs
	vm.cls_arith_exc = find_class_by_name(vm, "java/lang/ArithmeticException")
	vm.cls_npe       = find_class_by_name(vm, "java/lang/NullPointerException")
	vm.cls_oob_exc   = find_class_by_name(vm, "java/lang/ArrayIndexOutOfBoundsException")
	vm.cls_cce_exc   = find_class_by_name(vm, "java/lang/ClassCastException")

	return remaining == 0
}

resolve_fieldref :: proc "contextless" (vm: ^JVM, cur_cid: i32, cp_idx: u16, want_static: bool) -> (i32, i32, bool) {
	cls := &vm.classes[cur_cid]
	fr := cls.cp[cp_idx]
	if fr.tag != .Fieldref do return -1, -1, false
	target_cid := resolve_cp_class(vm, cur_cid, fr.idx1)
	if target_cid < 0 do return -1, -1, false
	nat := cls.cp[fr.idx2]
	ne := cls.cp[nat.idx1]

	// Walk class hierarchy upward to locate field
	c := target_cid
	for c >= 0 {
		tc := &vm.classes[c]
		for f in 0..<int(tc.field_count) {
			fld := &tc.fields[f]
			is_st := (fld.access_flags & ACC_STATIC) != 0
			if is_st != want_static do continue
			fne := tc.cp[fld.name_idx]
			if utf8_eq_pool(vm.utf8_pool[:], fne.idx1, fne.idx2, ne.idx1, ne.idx2) {
				return c, fld.slot_offset, true
			}
		}
		c = tc.super_id
	}
	return -1, -1, false
}

find_method_in_class :: proc "contextless" (vm: ^JVM, cid: i32, noff, nlen, doff, dlen: u16) -> (i32, i32, bool) {
	c := cid
	for c >= 0 {
		tc := &vm.classes[c]
		for m in 0..<int(tc.method_count) {
			meth := &tc.methods[m]
			mne := tc.cp[meth.name_idx]
			mde := tc.cp[meth.desc_idx]
			if utf8_eq_pool(vm.utf8_pool[:], mne.idx1, mne.idx2, noff, nlen) &&
			   utf8_eq_pool(vm.utf8_pool[:], mde.idx1, mde.idx2, doff, dlen) {
				return c, i32(m), true
			}
		}
		c = tc.super_id
	}
	return -1, -1, false
}

// Resolve Methodref -> (resolved_class_id, method_idx, arg_slots, vtable_slot)
resolve_methodref :: proc "contextless" (vm: ^JVM, cur_cid: i32, cp_idx: u16) -> (i32, i32, i32, i32, bool) {
	cls := &vm.classes[cur_cid]
	mr := cls.cp[cp_idx]
	if mr.tag != .Methodref do return -1, -1, 0, -1, false
	target_cid := resolve_cp_class(vm, cur_cid, mr.idx1)
	if target_cid < 0 do return -1, -1, 0, -1, false
	nat := cls.cp[mr.idx2]
	ne := cls.cp[nat.idx1]
	de := cls.cp[nat.idx2]

	rcid, midx, ok := find_method_in_class(vm, target_cid, ne.idx1, ne.idx2, de.idx1, de.idx2)
	if !ok do return -1, -1, 0, -1, false
	meth := &vm.classes[rcid].methods[midx]

	// Look up vtable slot in target_cid
	vslot := meth.vtable_slot
	if vslot < 0 {
		tc := &vm.classes[target_cid]
		for v in 0..<int(tc.vtable_count) {
			ve := &tc.vtable[v]
			if utf8_eq_pool(vm.utf8_pool[:], ve.name_off, ve.name_len, ne.idx1, ne.idx2) &&
			   utf8_eq_pool(vm.utf8_pool[:], ve.desc_off, ve.desc_len, de.idx1, de.idx2) {
				vslot = i32(v)
				break
			}
		}
	}
	return rcid, midx, meth.arg_slots, vslot, true
}
