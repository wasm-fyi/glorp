package main

import "core:simd"

// Per-function abstract initialization lattice using 16-lane SIMD vectors per local.
AbsState :: struct {
	fields:    [MAX_LOCALS]#simd[16]u8,
	reachable: bool,
}

state_clear :: proc "contextless" (s: ^AbsState, local_count: u8) {
	s.reachable = false
	zero: #simd[16]u8
	for i in 0 ..< int(local_count) {
		s.fields[i] = zero
	}
}

state_copy :: proc "contextless" (dst: ^AbsState, src: ^AbsState, local_count: u8) {
	dst.reachable = src.reachable
	for i in 0 ..< int(local_count) {
		dst.fields[i] = src.fields[i]
	}
}

// Vectorized 16-lane lattice join:
//   Uninit(0) join Uninit(0) -> Uninit(0)
//   Init(1)   join Init(1)   -> Init(1)
//   Moved(2)  join Moved(2)  -> Moved(2)
//   Moved(2)  join Uninit(0) -> Moved(2)   (neither owns a value)
//   Anything mixing Init(1) with non-Init or involving MaybeInit(3) -> MaybeInit(3)
join_lane_vec :: proc "contextless" (a: #simd[16]u8, b: #simd[16]u8) -> #simd[16]u8 {
	eq := simd.lanes_eq(a, b)
	// Check if one is Uninit(0) and the other is Moved(2)
	z := #simd[16]u8{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
	m := #simd[16]u8{2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2}
	mb := #simd[16]u8{3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3}

	a_is_0 := simd.lanes_eq(a, z)
	b_is_2 := simd.lanes_eq(b, m)
	a_is_2 := simd.lanes_eq(a, m)
	b_is_0 := simd.lanes_eq(b, z)
	zero_moved := (a_is_0 & b_is_2) | (a_is_2 & b_is_0)

	// Start with MaybeInit everywhere, then override Moved+Uninit -> Moved, then eq -> a
	res := simd.select(zero_moved, m, mb)
	res = simd.select(eq, a, res)
	return res
}

join_state :: proc "contextless" (dst: ^AbsState, src: ^AbsState, local_count: u8) -> (bool, u32) {
	if !src.reachable {
		return false, 0
	}
	if !dst.reachable {
		state_copy(dst, src, local_count)
		return true, u32(local_count)
	}
	changed := false
	diff_locals: u32 = 0
	for i in 0 ..< int(local_count) {
		old_v := dst.fields[i]
		new_v := join_lane_vec(old_v, src.fields[i])
		eq_lanes := simd.lanes_eq(old_v, new_v)
		mask := transmute(u16)simd.extract_msbs(eq_lanes)
		if mask != 0xFFFF {
			dst.fields[i] = new_v
			changed = true
			diff_locals += 1
		}
	}
	return changed, diff_locals
}

get_field :: proc "contextless" (s: ^AbsState, local: u8, field: u8) -> InitState {
	arr := transmute([16]u8)s.fields[local]
	return InitState(arr[field])
}

set_field :: proc "contextless" (s: ^AbsState, local: u8, field: u8, st: InitState) {
	arr := transmute([16]u8)s.fields[local]
	arr[field] = u8(st)
	s.fields[local] = transmute(#simd[16]u8)arr
}

set_place_state :: proc "contextless" (s: ^AbsState, p: Place, st: InitState) {
	arr := transmute([16]u8)s.fields[p.local]
	end := int(p.field_start) + int(p.field_len)
	if end > MAX_FIELDS do end = MAX_FIELDS
	for f in int(p.field_start) ..< end {
		arr[f] = u8(st)
	}
	s.fields[p.local] = transmute(#simd[16]u8)arr
}

// Compute bitmasks summarizing field states for a local's drop-bearing fields.
summarize_local_drop :: proc "contextless" (s: ^AbsState, decl: ^LocalDecl, local: u8) -> (u16, u16, u16) {
	arr := transmute([16]u8)s.fields[local]
	static_mask: u16 = 0
	maybe_mask: u16 = 0
	moved_mask: u16 = 0
	fc := int(decl.field_count)
	if fc > MAX_FIELDS do fc = MAX_FIELDS
	for f in 0 ..< fc {
		bit := u16(1) << u16(f)
		if (decl.has_drop_mask & bit) == 0 do continue
		switch InitState(arr[f]) {
		case .Init:
			static_mask |= bit
		case .MaybeInit:
			maybe_mask |= bit
		case .Moved, .Uninit:
			moved_mask |= bit
		}
	}
	return static_mask, maybe_mask, moved_mask
}
