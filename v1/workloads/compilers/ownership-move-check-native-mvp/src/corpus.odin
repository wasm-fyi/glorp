package main

init_func :: proc "contextless" (fn: ^MirFunc) {
	fn.local_count = 0
	fn.block_count = 0
	fn.entry = 0
	for i in 0 ..< MAX_BLOCKS {
		fn.blocks[i].stmt_count = 0
		fn.blocks[i].term = .Return
		fn.blocks[i].succ0 = -1
		fn.blocks[i].succ1 = -1
	}
}

add_local :: proc "contextless" (fn: ^MirFunc, kind: TypeKind, field_count: u8, copy_mask: u16, has_drop_mask: u16) -> u8 {
	id := fn.local_count
	fn.locals[id] = LocalDecl{
		kind          = kind,
		field_count   = field_count,
		copy_mask     = copy_mask,
		has_drop_mask = has_drop_mask,
	}
	fn.local_count += 1
	return id
}

push_stmt :: proc "contextless" (fn: ^MirFunc, bb: u8, st: Stmt) {
	b := &fn.blocks[bb]
	if int(b.stmt_count) < MAX_STMTS {
		b.stmts[b.stmt_count] = st
		b.stmt_count += 1
	}
}

set_term :: proc "contextless" (fn: ^MirFunc, bb: u8, term: TermKind, s0: i8, s1: i8) {
	fn.blocks[bb].term = term
	fn.blocks[bb].succ0 = s0
	fn.blocks[bb].succ1 = s1
}

// KAT 1: Conditional move across diamond branch requiring 1 DropFlag and CondDrop at join.
build_kat_conditional_drop :: proc "contextless" (fn: ^MirFunc) {
	init_func(fn)
	fn.block_count = 4
	x := add_local(fn, .OwnedHandle, 1, 0, 1)
	y := add_local(fn, .OwnedHandle, 1, 0, 1)

	push_stmt(fn, 0, Stmt{kind = .StorageLive, dst = Place{x, 0, 1}})
	push_stmt(fn, 0, Stmt{kind = .StorageLive, dst = Place{y, 0, 1}})
	push_stmt(fn, 0, Stmt{kind = .AssignInit, dst = Place{x, 0, 1}})
	set_term(fn, 0, .Branch, 1, 2)

	// Branch 1 moves x -> y and drops y
	push_stmt(fn, 1, Stmt{kind = .MovePlace, dst = Place{y, 0, 1}, src = Place{x, 0, 1}})
	push_stmt(fn, 1, Stmt{kind = .DropLocal, dst = Place{y, 0, 1}})
	set_term(fn, 1, .Goto, 3, -1)

	// Branch 2 leaves x initialized
	set_term(fn, 2, .Goto, 3, -1)

	// Join block drops x (MaybeInit -> CondDrop!)
	push_stmt(fn, 3, Stmt{kind = .DropLocal, dst = Place{x, 0, 1}})
	push_stmt(fn, 3, Stmt{kind = .StorageDead, dst = Place{x, 0, 1}})
	push_stmt(fn, 3, Stmt{kind = .StorageDead, dst = Place{y, 0, 1}})
	set_term(fn, 3, .Return, -1, -1)
}

// KAT 2: Partial move of struct field 1, reinit of field 1, then whole-struct UsePlace (must have 0 errors!).
build_kat_partial_reinit :: proc "contextless" (fn: ^MirFunc) {
	init_func(fn)
	fn.block_count = 3
	// Struct with 4 fields: fields 0,1,2 are owned, field 3 is Copy
	s := add_local(fn, .StructType, 4, 0b1000, 0b0111)
	tmp := add_local(fn, .OwnedHandle, 1, 0, 1)

	push_stmt(fn, 0, Stmt{kind = .StorageLive, dst = Place{s, 0, 4}})
	push_stmt(fn, 0, Stmt{kind = .StorageLive, dst = Place{tmp, 0, 1}})
	push_stmt(fn, 0, Stmt{kind = .AssignInit, dst = Place{s, 0, 4}})
	// Move field 1 out of s into tmp
	push_stmt(fn, 0, Stmt{kind = .MovePlace, dst = Place{tmp, 0, 1}, src = Place{s, 1, 1}})
	// Use remaining fields 0 and 2..3 (allowed!)
	push_stmt(fn, 0, Stmt{kind = .UsePlace, src = Place{s, 0, 1}})
	push_stmt(fn, 0, Stmt{kind = .UsePlace, src = Place{s, 2, 2}})
	set_term(fn, 0, .Goto, 1, -1)

	// Reinit field 1 and drop tmp
	push_stmt(fn, 1, Stmt{kind = .ReinitField, dst = Place{s, 1, 1}})
	push_stmt(fn, 1, Stmt{kind = .DropLocal, dst = Place{tmp, 0, 1}})
	set_term(fn, 1, .Goto, 2, -1)

	// Now whole struct s is Init again -> UsePlace(s) must succeed, then StaticDrop(s)
	push_stmt(fn, 2, Stmt{kind = .UsePlace, src = Place{s, 0, 4}})
	push_stmt(fn, 2, Stmt{kind = .DropLocal, dst = Place{s, 0, 4}})
	set_term(fn, 2, .Return, -1, -1)
}

// KAT 3: Illegal use-after-move across branch (must catch UseMaybeInit / UseAfterMove).
build_kat_illegal_use :: proc "contextless" (fn: ^MirFunc) {
	init_func(fn)
	fn.block_count = 4
	s := add_local(fn, .StructType, 3, 0, 0b111)
	sink := add_local(fn, .OwnedHandle, 1, 0, 1)

	push_stmt(fn, 0, Stmt{kind = .AssignInit, dst = Place{s, 0, 3}})
	set_term(fn, 0, .Branch, 1, 2)

	// Branch 1 moves field 2
	push_stmt(fn, 1, Stmt{kind = .MovePlace, dst = Place{sink, 0, 1}, src = Place{s, 2, 1}})
	set_term(fn, 1, .Goto, 3, -1)

	set_term(fn, 2, .Goto, 3, -1)

	// Block 3 illegally uses whole struct s while field 2 is MaybeInit!
	push_stmt(fn, 3, Stmt{kind = .UsePlace, src = Place{s, 0, 3}})
	// And illegally moves field 2 again!
	push_stmt(fn, 3, Stmt{kind = .MovePlace, dst = Place{sink, 0, 1}, src = Place{s, 2, 1}})
	push_stmt(fn, 3, Stmt{kind = .DropLocal, dst = Place{s, 0, 3}})
	push_stmt(fn, 3, Stmt{kind = .DropLocal, dst = Place{sink, 0, 1}})
	set_term(fn, 3, .Return, -1, -1)
}

// KAT 4: Loop moving and reinitializing across backedge.
build_kat_loop_reinit :: proc "contextless" (fn: ^MirFunc) {
	init_func(fn)
	fn.block_count = 4
	buf := add_local(fn, .StructType, 4, 0b0001, 0b1110)
	consumer := add_local(fn, .OwnedHandle, 1, 0, 1)

	// bb0: init buf
	push_stmt(fn, 0, Stmt{kind = .AssignInit, dst = Place{buf, 0, 4}})
	set_term(fn, 0, .Goto, 1, -1)

	// bb1: loop header -> branch to body (2) or exit (3)
	push_stmt(fn, 1, Stmt{kind = .UsePlace, src = Place{buf, 0, 4}})
	set_term(fn, 1, .Branch, 2, 3)

	// bb2: move field 2 to consumer, drop consumer, reinit field 2, backedge to bb1
	push_stmt(fn, 2, Stmt{kind = .MovePlace, dst = Place{consumer, 0, 1}, src = Place{buf, 2, 1}})
	push_stmt(fn, 2, Stmt{kind = .DropLocal, dst = Place{consumer, 0, 1}})
	push_stmt(fn, 2, Stmt{kind = .ReinitField, dst = Place{buf, 2, 1}})
	set_term(fn, 2, .Goto, 1, -1)

	// bb3: exit drops buf statically
	push_stmt(fn, 3, Stmt{kind = .DropLocal, dst = Place{buf, 0, 4}})
	set_term(fn, 3, .Return, -1, -1)
}

// Procedural multi-block MIR generator with deterministic PRNG
next_rng :: proc "contextless" (seed: ^u64) -> u64 {
	seed^ += 0x9e3779b97f4a7c15
	z := seed^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

build_procedural_mir :: proc "contextless" (fn: ^MirFunc, case_idx: u32) {
	init_func(fn)
	rng := u64(0x13572468ACE00001) + u64(case_idx) * 0x9E3779B97F4A7C15

	n_locals := 5 + int(next_rng(&rng) % 4)
	for i in 0 ..< n_locals {
		fc := u8(4 + (next_rng(&rng) % 4))
		cmask: u16 = 1 // field 0 is Copy scalar, fields 1..fc-1 are owned drop-bearing
		dmask: u16 = ((u16(1) << u16(fc)) - 1) & ~u16(1)
		_ = add_local(fn, .StructType, fc, cmask, dmask)
	}
	// Dedicated 1-field owned sink local
	sink := add_local(fn, .OwnedHandle, 1, 0, 1)
	total_locals := n_locals + 1

	diamonds := 2 + int(next_rng(&rng) % 3)
	// bb0: entry, initialize all struct locals and sink
	for i in 0 ..< total_locals {
		push_stmt(fn, 0, Stmt{kind = .StorageLive, dst = Place{u8(i), 0, fn.locals[i].field_count}})
		push_stmt(fn, 0, Stmt{kind = .AssignInit, dst = Place{u8(i), 0, fn.locals[i].field_count}})
	}

	cur_bb: u8 = 0
	next_bb: u8 = 1
	// Track which fields have been potentially moved in earlier diamonds so valid tests stay valid
	used_mask: [MAX_LOCALS]u16

	for d in 0 ..< diamonds {
		left := next_bb
		right := next_bb + 1
		join := next_bb + 2
		next_bb += 3

		set_term(fn, cur_bb, .Branch, i8(left), i8(right))

		// Pick distinct (loc_a, fld_a) with drop-bearing, unmoved field
		loc_a := u8(d % n_locals)
		fld_a: u8 = 1
		found_a := false
		for try_l in 0 ..< n_locals {
			cand := u8((d + try_l) % n_locals)
			for f in 1 ..< int(fn.locals[cand].field_count) {
				bit := u16(1) << u16(f)
				if (fn.locals[cand].has_drop_mask & bit) != 0 && (used_mask[cand] & bit) == 0 {
					loc_a = cand
					fld_a = u8(f)
					used_mask[cand] |= bit
					found_a = true
					break
				}
			}
			if found_a do break
		}

		// Left branch: drop old sink, move loc_a.fld_a -> sink, optionally reinit loc_a.fld_a
		push_stmt(fn, left, Stmt{kind = .DropLocal, dst = Place{sink, 0, 1}})
		push_stmt(fn, left, Stmt{kind = .MovePlace, dst = Place{sink, 0, 1}, src = Place{loc_a, fld_a, 1}})
		reinit_left := (case_idx % 3) != 1 && (next_rng(&rng) & 1) == 0
		if reinit_left {
			push_stmt(fn, left, Stmt{kind = .ReinitField, dst = Place{loc_a, fld_a, 1}})
			used_mask[loc_a] &~= (u16(1) << u16(fld_a))
		}
		set_term(fn, left, .Goto, i8(join), -1)

		// Right branch: pick another unmoved field to use or move
		loc_b := u8((d + 1) % n_locals)
		fld_b: u8 = 1
		found_b := false
		for try_l in 0 ..< n_locals {
			cand := u8((d + 1 + try_l) % n_locals)
			for f in 1 ..< int(fn.locals[cand].field_count) {
				bit := u16(1) << u16(f)
				if (fn.locals[cand].has_drop_mask & bit) != 0 && (used_mask[cand] & bit) == 0 {
					loc_b = cand
					fld_b = u8(f)
					found_b = true
					break
				}
			}
			if found_b do break
		}
		if (next_rng(&rng) & 1) == 0 {
			push_stmt(fn, right, Stmt{kind = .UsePlace, src = Place{loc_b, fld_b, 1}})
		} else {
			push_stmt(fn, right, Stmt{kind = .DropLocal, dst = Place{sink, 0, 1}})
			push_stmt(fn, right, Stmt{kind = .MovePlace, dst = Place{sink, 0, 1}, src = Place{loc_b, fld_b, 1}})
			used_mask[loc_b] |= (u16(1) << u16(fld_b))
		}
		set_term(fn, right, .Goto, i8(join), -1)

		// On (case_idx % 3) == 1, inject an intentional use-after-maybe-move in join!
		if (case_idx % 3) == 1 && d == 0 {
			push_stmt(fn, join, Stmt{kind = .UsePlace, src = Place{loc_a, 0, fn.locals[loc_a].field_count}})
		}
		cur_bb = join
	}

	// Exit: drop all locals cleanly
	for i in 0 ..< total_locals {
		push_stmt(fn, cur_bb, Stmt{kind = .DropLocal, dst = Place{u8(i), 0, fn.locals[i].field_count}})
	}
	set_term(fn, cur_bb, .Return, -1, -1)
	fn.block_count = next_bb
}
