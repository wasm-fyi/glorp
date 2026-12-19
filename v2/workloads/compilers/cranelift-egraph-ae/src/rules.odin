package main

is_pow2_pos :: proc "contextless" (v: i64) -> (u8, bool) {
	if v <= 0 { return 0, false }
	uv := u64(v)
	if (uv & (uv - 1)) != 0 { return 0, false }
	shift: u8 = 0
	for (uv >> shift) > 1 {
		shift += 1
	}
	return shift, true
}

/// ISLE-style algebraic rewrite & constant folding applied at e-node insertion.
/// Uses `Union(orig, simplified)` to preserve both representations in the aegraph.
eg_insert_with_rules :: proc "contextless" (
	eg: ^EGraph,
	op: Opcode,
	a0, a1, a2: i16,
	imm: i64,
	cur_blk: i16,
) -> i16 {
	// Resolve operands to their current best representation for pattern matching
	b0 := a0 >= 0 ? eg.nodes[a0].best_id : -1
	b1 := a1 >= 0 ? eg.nodes[a1].best_id : -1
	b2 := a2 >= 0 ? eg.nodes[a2].best_id : -1

	// Constant folding check
	c0 := a0 >= 0 && eg.nodes[a0].is_const
	c1 := a1 >= 0 && eg.nodes[a1].is_const
	c2 := a2 >= 0 && eg.nodes[a2].is_const
	v0 := c0 ? eg.nodes[a0].const_v : 0
	v1 := c1 ? eg.nodes[a1].const_v : 0
	v2 := c2 ? eg.nodes[a2].const_v : 0

	if op != .Iconst {
		// Unary constant fold
		if c0 && a1 < 0 && a2 < 0 {
			res: i64 = 0
			folded := true
			#partial switch op {
			case .Sext8:
				res = i64(i8(v0))
			case .Sext16:
				res = i64(i16(v0))
			case .Sext32:
				res = i64(i32(v0))
			case .Copy:
				res = v0
			case:
				folded = false
			}
			if folded {
				eg.rules_fired += 1
				cid, _ := eg_lookup_or_insert_pure(eg, .Iconst, -1, -1, -1, res, cur_blk)
				return cid
			}
		}

		// Binary constant fold
		if c0 && c1 && a2 < 0 {
			res: i64 = 0
			folded := true
			#partial switch op {
			case .Iadd:
				res = v0 + v1
			case .Isub:
				res = v0 - v1
			case .Imul:
				res = v0 * v1
			case .Band:
				res = v0 & v1
			case .Bor:
				res = v0 | v1
			case .Bxor:
				res = v0 ~ v1
			case .Ishl:
				res = v0 << (u64(v1) & 63)
			case .Ushr:
				res = i64(u64(v0) >> (u64(v1) & 63))
			case .Sshr:
				res = v0 >> (u64(v1) & 63)
			case .IcmpEq:
				res = v0 == v1 ? 1 : 0
			case .IcmpSlt:
				res = v0 < v1 ? 1 : 0
			case:
				folded = false
			}
			if folded {
				eg.rules_fired += 1
				cid, _ := eg_lookup_or_insert_pure(eg, .Iconst, -1, -1, -1, res, cur_blk)
				return cid
			}
		}
	}

	// Insert canonical e-node first
	orig_id, _ := eg_lookup_or_insert_pure(eg, op, b0, b1, b2, imm, cur_blk)

	// Algebraic identities & strength reductions (emit Union(orig_id, simpler_id))
	#partial switch op {
	case .Iadd:
		if c1 && v1 == 0 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, a0)
		}
		if c0 && v0 == 0 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, a1)
		}
		// Reassociate: (x + c1) + c2 -> x + (c1 + c2)
		if b0 >= 0 && eg.nodes[b0].kind == .Pure && eg.nodes[b0].op == .Iadd && c1 {
			inner_r := eg.nodes[b0].args[1]
			if inner_r >= 0 && eg.nodes[inner_r].is_const {
				sum_c := eg.nodes[inner_r].const_v + v1
				kc, _ := eg_lookup_or_insert_pure(eg, .Iconst, -1, -1, -1, sum_c, cur_blk)
				reassoc, _ := eg_lookup_or_insert_pure(eg, .Iadd, eg.nodes[b0].args[0], kc, -1, 0, cur_blk)
				eg.rules_fired += 1
				return eg_union(eg, orig_id, reassoc)
			}
		}

	case .Isub:
		if c1 && v1 == 0 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, a0)
		}
		if b0 == b1 && b0 >= 0 {
			eg.rules_fired += 1
			z, _ := eg_lookup_or_insert_pure(eg, .Iconst, -1, -1, -1, 0, cur_blk)
			return eg_union(eg, orig_id, z)
		}

	case .Imul:
		if (c1 && v1 == 0) || (c0 && v0 == 0) {
			eg.rules_fired += 1
			z, _ := eg_lookup_or_insert_pure(eg, .Iconst, -1, -1, -1, 0, cur_blk)
			return eg_union(eg, orig_id, z)
		}
		if c1 && v1 == 1 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, a0)
		}
		if c0 && v0 == 1 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, a1)
		}
		// Strength reduction: x * 2^k -> x << k
		if c1 {
			if sh, ok := is_pow2_pos(v1); ok && sh > 0 {
				sh_c, _ := eg_lookup_or_insert_pure(eg, .Iconst, -1, -1, -1, i64(sh), cur_blk)
				shl, _ := eg_lookup_or_insert_pure(eg, .Ishl, b0, sh_c, -1, 0, cur_blk)
				eg.rules_fired += 1
				return eg_union(eg, orig_id, shl)
			}
		}
		if c0 {
			if sh, ok := is_pow2_pos(v0); ok && sh > 0 {
				sh_c, _ := eg_lookup_or_insert_pure(eg, .Iconst, -1, -1, -1, i64(sh), cur_blk)
				shl, _ := eg_lookup_or_insert_pure(eg, .Ishl, b1, sh_c, -1, 0, cur_blk)
				eg.rules_fired += 1
				return eg_union(eg, orig_id, shl)
			}
		}

	case .Band:
		if (c1 && v1 == 0) || (c0 && v0 == 0) {
			eg.rules_fired += 1
			z, _ := eg_lookup_or_insert_pure(eg, .Iconst, -1, -1, -1, 0, cur_blk)
			return eg_union(eg, orig_id, z)
		}
		if c1 && v1 == -1 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, a0)
		}
		if b0 == b1 && b0 >= 0 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, a0)
		}
		// (x & c1) & c2 -> x & (c1 & c2)
		if b0 >= 0 && eg.nodes[b0].kind == .Pure && eg.nodes[b0].op == .Band && c1 {
			inner_r := eg.nodes[b0].args[1]
			if inner_r >= 0 && eg.nodes[inner_r].is_const {
				mc, _ := eg_lookup_or_insert_pure(eg, .Iconst, -1, -1, -1, eg.nodes[inner_r].const_v & v1, cur_blk)
				comb, _ := eg_lookup_or_insert_pure(eg, .Band, eg.nodes[b0].args[0], mc, -1, 0, cur_blk)
				eg.rules_fired += 1
				return eg_union(eg, orig_id, comb)
			}
		}

	case .Bor:
		if c1 && v1 == 0 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, a0)
		}
		if (c1 && v1 == -1) || (c0 && v0 == -1) {
			eg.rules_fired += 1
			m1, _ := eg_lookup_or_insert_pure(eg, .Iconst, -1, -1, -1, -1, cur_blk)
			return eg_union(eg, orig_id, m1)
		}
		if b0 == b1 && b0 >= 0 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, a0)
		}

	case .Bxor:
		if c1 && v1 == 0 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, a0)
		}
		if c0 && v0 == 0 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, a1)
		}
		if b0 == b1 && b0 >= 0 {
			eg.rules_fired += 1
			z, _ := eg_lookup_or_insert_pure(eg, .Iconst, -1, -1, -1, 0, cur_blk)
			return eg_union(eg, orig_id, z)
		}
		// (x ^ y) ^ y -> x
		if b0 >= 0 && eg.nodes[b0].kind == .Pure && eg.nodes[b0].op == .Bxor {
			if eg.nodes[b0].args[1] == b1 {
				eg.rules_fired += 1
				return eg_union(eg, orig_id, eg.nodes[b0].args[0])
			}
			if eg.nodes[b0].args[0] == b1 {
				eg.rules_fired += 1
				return eg_union(eg, orig_id, eg.nodes[b0].args[1])
			}
		}

	case .Sext8:
		if b0 >= 0 && eg.nodes[b0].kind == .Pure && eg.nodes[b0].op == .Sext8 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, b0)
		}
	case .Sext16:
		if b0 >= 0 && eg.nodes[b0].kind == .Pure && (eg.nodes[b0].op == .Sext8 || eg.nodes[b0].op == .Sext16) {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, b0)
		}
	case .Sext32:
		if b0 >= 0 && eg.nodes[b0].kind == .Pure && (eg.nodes[b0].op == .Sext8 || eg.nodes[b0].op == .Sext16 || eg.nodes[b0].op == .Sext32) {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, b0)
		}

	case .IcmpEq:
		if b0 == b1 && b0 >= 0 {
			eg.rules_fired += 1
			one, _ := eg_lookup_or_insert_pure(eg, .Iconst, -1, -1, -1, 1, cur_blk)
			return eg_union(eg, orig_id, one)
		}

	case .Select:
		if c0 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, v0 != 0 ? a1 : a2)
		}
		if b1 == b2 && b1 >= 0 {
			eg.rules_fired += 1
			return eg_union(eg, orig_id, a1)
		}
		_ = c2
		_ = v2
	}

	return orig_id
}
