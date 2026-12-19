package main

import "core:simd"

I32x4 :: #simd[4]i32
U32x4 :: #simd[4]u32

load_i32x4 :: #force_inline proc "contextless" (arr: ^[MAX_WMES]i32, idx: u32) -> I32x4 {
	return I32x4{arr[idx], arr[idx + 1], arr[idx + 2], arr[idx + 3]}
}

load_u32x4 :: #force_inline proc "contextless" (arr: ^[MAX_WMES]u32, idx: u32) -> U32x4 {
	return U32x4{arr[idx], arr[idx + 1], arr[idx + 2], arr[idx + 3]}
}

load_alive_mask4 :: #force_inline proc "contextless" (arr: ^[MAX_WMES]u8, idx: u32) -> U32x4 {
	return U32x4{
		arr[idx] != 0 ? u32(0xFFFFFFFF) : 0,
		arr[idx + 1] != 0 ? u32(0xFFFFFFFF) : 0,
		arr[idx + 2] != 0 ? u32(0xFFFFFFFF) : 0,
		arr[idx + 3] != 0 ? u32(0xFFFFFFFF) : 0,
	}
}

// Evaluates 4 WMEs in parallel against an AlphaNode using simd128 predicates.
// Multi-value return: (4-bit lane match mask, number of matching lanes).
alpha_eval_4_simd :: proc "contextless" (vm: ^ReteVM, node: ^AlphaNode, base: u32) -> (u32, u32) {
	v_attr := load_i32x4(&vm.wme_attr, base)
	v_val  := load_i32x4(&vm.wme_val, base)
	v_tags := load_u32x4(&vm.wme_tags, base)
	v_live := load_alive_mask4(&vm.wme_alive, base)

	exp_attr := I32x4{node.attr_expected, node.attr_expected, node.attr_expected, node.attr_expected}
	m_attr   := transmute(U32x4)simd.lanes_eq(v_attr, exp_attr)

	v_arg1 := I32x4{node.arg1, node.arg1, node.arg1, node.arg1}
	v_arg2 := I32x4{node.arg2, node.arg2, node.arg2, node.arg2}
	v_tmask := U32x4{node.tag_mask, node.tag_mask, node.tag_mask, node.tag_mask}
	v_zero  := U32x4{0, 0, 0, 0}

	m_pred: U32x4
	switch node.op {
	case .EQ:
		m_pred = transmute(U32x4)simd.lanes_eq(v_val, v_arg1)
	case .NEQ:
		m_pred = transmute(U32x4)simd.lanes_ne(v_val, v_arg1)
	case .GT:
		m_pred = transmute(U32x4)simd.lanes_gt(v_val, v_arg1)
	case .LT:
		m_pred = transmute(U32x4)simd.lanes_lt(v_val, v_arg1)
	case .GE:
		m_pred = transmute(U32x4)simd.lanes_ge(v_val, v_arg1)
	case .RANGE:
		m_lo := transmute(U32x4)simd.lanes_ge(v_val, v_arg1)
		m_hi := transmute(U32x4)simd.lanes_le(v_val, v_arg2)
		m_pred = m_lo & m_hi
	case .MASK_ANY:
		masked := v_tags & v_tmask
		m_pred = transmute(U32x4)simd.lanes_ne(masked, v_zero)
	case .MASK_ALL:
		masked := v_tags & v_tmask
		m_pred = transmute(U32x4)simd.lanes_eq(masked, v_tmask)
	}

	m_tag: U32x4 = U32x4{0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF}
	if node.tag_mask != 0 && node.op != .MASK_ANY && node.op != .MASK_ALL {
		masked := v_tags & v_tmask
		m_tag = transmute(U32x4)simd.lanes_ne(masked, v_zero)
	}

	final_mask := v_live & m_attr & m_pred & m_tag
	lanes := simd.to_array(final_mask)

	bits: u32 = 0
	cnt: u32 = 0
	if lanes[0] != 0 { bits |= 1; cnt += 1 }
	if lanes[1] != 0 { bits |= 2; cnt += 1 }
	if lanes[2] != 0 { bits |= 4; cnt += 1 }
	if lanes[3] != 0 { bits |= 8; cnt += 1 }
	return bits, cnt
}

// Evaluates a single WME against all alpha nodes using 4-way SIMD batches across nodes or single-lane SIMD.
// Updates alpha bitmasks and returns (first_matched_alpha, total_matched_alphas) via multi-value return.
alpha_filter_single_wme :: proc "contextless" (vm: ^ReteVM, wme_idx: u32) -> (u32, u32) {
	word_idx := wme_idx >> 5
	bit_mask := u32(1) << (wme_idx & 31)
	first_alpha: u32 = 0xFFFFFFFF
	hits: u32 = 0

	w_attr := vm.wme_attr[wme_idx]
	w_val  := vm.wme_val[wme_idx]
	w_tags := vm.wme_tags[wme_idx]

	n := vm.num_alphas
	i: u32 = 0
	for i + 4 <= n {
		a0 := &vm.alphas[i + 0]
		a1 := &vm.alphas[i + 1]
		a2 := &vm.alphas[i + 2]
		a3 := &vm.alphas[i + 3]

		// Pack 4 alpha nodes' expected attrs into a SIMD128 vector
		v_exp_attr := I32x4{a0.attr_expected, a1.attr_expected, a2.attr_expected, a3.attr_expected}
		v_w_attr   := I32x4{w_attr, w_attr, w_attr, w_attr}
		attr_eq    := simd.to_array(transmute(U32x4)simd.lanes_eq(v_w_attr, v_exp_attr))

		v_arg1  := I32x4{a0.arg1, a1.arg1, a2.arg1, a3.arg1}
		v_arg2  := I32x4{a0.arg2, a1.arg2, a2.arg2, a3.arg2}
		v_w_val := I32x4{w_val, w_val, w_val, w_val}

		eq_arr := simd.to_array(transmute(U32x4)simd.lanes_eq(v_w_val, v_arg1))
		gt_arr := simd.to_array(transmute(U32x4)simd.lanes_gt(v_w_val, v_arg1))
		lt_arr := simd.to_array(transmute(U32x4)simd.lanes_lt(v_w_val, v_arg1))
		ge_arr := simd.to_array(transmute(U32x4)simd.lanes_ge(v_w_val, v_arg1))
		le_arr := simd.to_array(transmute(U32x4)simd.lanes_le(v_w_val, v_arg2))

		v_tmask := U32x4{a0.tag_mask, a1.tag_mask, a2.tag_mask, a3.tag_mask}
		v_w_tag := U32x4{w_tags, w_tags, w_tags, w_tags}
		v_and   := v_w_tag & v_tmask
		tag_any := simd.to_array(transmute(U32x4)simd.lanes_ne(v_and, U32x4{0, 0, 0, 0}))
		tag_all := simd.to_array(transmute(U32x4)simd.lanes_eq(v_and, v_tmask))

		vm.alpha_checks += 4
		for lane in 0..<4 {
			if attr_eq[lane] == 0 { continue }
			node := &vm.alphas[i + u32(lane)]
			ok := false
			switch node.op {
			case .EQ:       ok = eq_arr[lane] != 0
			case .NEQ:      ok = eq_arr[lane] == 0
			case .GT:       ok = gt_arr[lane] != 0
			case .LT:       ok = lt_arr[lane] != 0
			case .GE:       ok = ge_arr[lane] != 0
			case .RANGE:    ok = (ge_arr[lane] != 0) && (le_arr[lane] != 0)
			case .MASK_ANY: ok = tag_any[lane] != 0
			case .MASK_ALL: ok = tag_all[lane] != 0
			}
			if ok && node.tag_mask != 0 && node.op != .MASK_ANY && node.op != .MASK_ALL {
				ok = tag_any[lane] != 0
			}
			if ok {
				if (node.bitmask[word_idx] & bit_mask) == 0 {
					node.bitmask[word_idx] |= bit_mask
					node.match_count += 1
				}
				if first_alpha == 0xFFFFFFFF { first_alpha = i + u32(lane) }
				hits += 1
			}
		}
		i += 4
	}

	for i < n {
		node := &vm.alphas[i]
		vm.alpha_checks += 1
		if w_attr == node.attr_expected {
			ok := false
			switch node.op {
			case .EQ:       ok = w_val == node.arg1
			case .NEQ:      ok = w_val != node.arg1
			case .GT:       ok = w_val > node.arg1
			case .LT:       ok = w_val < node.arg1
			case .GE:       ok = w_val >= node.arg1
			case .RANGE:    ok = w_val >= node.arg1 && w_val <= node.arg2
			case .MASK_ANY: ok = (w_tags & node.tag_mask) != 0
			case .MASK_ALL: ok = (w_tags & node.tag_mask) == node.tag_mask
			}
			if ok && node.tag_mask != 0 && node.op != .MASK_ANY && node.op != .MASK_ALL {
				ok = (w_tags & node.tag_mask) != 0
			}
			if ok {
				if (node.bitmask[word_idx] & bit_mask) == 0 {
					node.bitmask[word_idx] |= bit_mask
					node.match_count += 1
				}
				if first_alpha == 0xFFFFFFFF { first_alpha = i }
				hits += 1
			}
		}
		i += 1
	}

	return first_alpha, hits
}

// Scans an AlphaNode's bitmask 4x32-bit words at a time with simd128 to count & locate active WMEs.
// Returns (nonempty_word_groups, total_active_wmes) via multi-value return.
alpha_rebuild_scan_simd :: proc "contextless" (vm: ^ReteVM, alpha_id: u32) -> (u32, u32) {
	node := &vm.alphas[alpha_id]
	groups: u32 = 0
	total: u32 = 0
	// Reset and recompute via 4-wide WME eval over all live slots
	for w in 0..<WME_WORDS {
		node.bitmask[w] = 0
	}
	node.match_count = 0

	limit := vm.wme_count
	base: u32 = 0
	for base + 4 <= limit {
		bits, cnt := alpha_eval_4_simd(vm, node, base)
		if bits != 0 {
			w_idx := base >> 5
			shift := base & 31
			node.bitmask[w_idx] |= (bits << shift)
			node.match_count += cnt
			total += cnt
		}
		base += 4
	}
	for base < limit {
		if vm.wme_alive[base] != 0 && vm.wme_attr[base] == node.attr_expected {
			ok := false
			v := vm.wme_val[base]
			t := vm.wme_tags[base]
			switch node.op {
			case .EQ:       ok = v == node.arg1
			case .NEQ:      ok = v != node.arg1
			case .GT:       ok = v > node.arg1
			case .LT:       ok = v < node.arg1
			case .GE:       ok = v >= node.arg1
			case .RANGE:    ok = v >= node.arg1 && v <= node.arg2
			case .MASK_ANY: ok = (t & node.tag_mask) != 0
			case .MASK_ALL: ok = (t & node.tag_mask) == node.tag_mask
			}
			if ok && node.tag_mask != 0 && node.op != .MASK_ANY && node.op != .MASK_ALL {
				ok = (t & node.tag_mask) != 0
			}
			if ok {
				node.bitmask[base >> 5] |= u32(1) << (base & 31)
				node.match_count += 1
				total += 1
			}
		}
		base += 1
	}

	// SIMD128 scan across 4x32-bit bitmask words
	w: u32 = 0
	for w + 4 <= WME_WORDS {
		vw := U32x4{node.bitmask[w], node.bitmask[w + 1], node.bitmask[w + 2], node.bitmask[w + 3]}
		nz := simd.to_array(transmute(U32x4)simd.lanes_ne(vw, U32x4{0, 0, 0, 0}))
		if (nz[0] | nz[1] | nz[2] | nz[3]) != 0 {
			groups += 1
		}
		w += 4
	}
	return groups, total
}
