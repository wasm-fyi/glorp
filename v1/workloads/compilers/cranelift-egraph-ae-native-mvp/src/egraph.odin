package main

MAX_ENODES :: 1024
GVN_BUCKETS :: 512

ENodeKind :: enum u8 {
	Param = 0,
	Pure,
	Union,
}

ENode :: struct {
	kind:     ENodeKind,
	op:       Opcode,
	args:     [3]i16, // e-class / e-node IDs
	imm:      i64,
	// Union children:
	left:     i16,
	right:    i16,
	// Extraction & scoping metadata:
	def_blk:  i16, // earliest dominating block where all operands are available
	cost:     u32,
	best_id:  i16, // extracted best non-Union ENode ID
	has_best: bool,
	is_const: bool,
	const_v:  i64,
}

GvnEntry :: struct {
	key_op:   Opcode,
	a0:       i16,
	a1:       i16,
	a2:       i16,
	imm:      i64,
	node_id:  i16,
	scope_lv: u16,
	active:   bool,
}

EGraph :: struct {
	nodes:       [MAX_ENODES]ENode,
	num_nodes:   i16,
	val_to_eid:  [MAX_VALUES]i16,
	// Scoped GVN hash-cons table
	gvn:         [GVN_BUCKETS]GvnEntry,
	scope_stack: [MAX_ENODES]i16, // bucket indices added at each scope
	scope_top:   i32,
	scope_marks: [MAX_BLOCKS]i32,
	scope_depth: u16,
	// Stats
	gvn_hits:     u32,
	unions_made:  u32,
	rules_fired:  u32,
	licm_hoisted: u32,
}

eg_reset :: proc "contextless" (eg: ^EGraph) {
	eg.num_nodes = 0
	eg.scope_top = 0
	eg.scope_depth = 0
	eg.gvn_hits = 0
	eg.unions_made = 0
	eg.rules_fired = 0
	eg.licm_hoisted = 0
	for i in 0..<MAX_VALUES {
		eg.val_to_eid[i] = -1
	}
	for i in 0..<GVN_BUCKETS {
		eg.gvn[i].active = false
	}
}

eg_push_scope :: proc "contextless" (eg: ^EGraph) {
	eg.scope_marks[eg.scope_depth] = eg.scope_top
	eg.scope_depth += 1
}

eg_pop_scope :: proc "contextless" (eg: ^EGraph) {
	if eg.scope_depth == 0 { return }
	eg.scope_depth -= 1
	mark := eg.scope_marks[eg.scope_depth]
	for eg.scope_top > mark {
		eg.scope_top -= 1
		slot := eg.scope_stack[eg.scope_top]
		eg.gvn[slot].active = false
	}
}

op_cost :: proc "contextless" (op: Opcode) -> u32 {
	#partial switch op {
	case .Iconst:
		return 0
	case .Copy, .Sext8, .Sext16, .Sext32:
		return 1
	case .Iadd, .Isub, .Band, .Bor, .Bxor, .Ishl, .Ushr, .Sshr, .IcmpEq, .IcmpSlt:
		return 2
	case .Select:
		return 3
	case .Imul:
		return 5
	}
	return 2
}

eg_add_param :: proc "contextless" (eg: ^EGraph, val_id: i16, blk: i16) -> i16 {
	id := eg.num_nodes
	if id >= MAX_ENODES { return 0 }
	eg.num_nodes += 1
	n := &eg.nodes[id]
	n.kind = .Param
	n.op = .Nop
	n.args = {-1, -1, -1}
	n.imm = i64(val_id)
	n.def_blk = blk
	n.cost = 0
	n.best_id = id
	n.has_best = true
	n.is_const = false
	eg.val_to_eid[val_id] = id
	return id
}

gvn_hash :: proc "contextless" (op: Opcode, a0, a1, a2: i16, imm: i64) -> u32 {
	h := u32(op) * 2654435761
	h ~= u32(a0 + 17) * 2246822519
	h ~= u32(a1 + 31) * 3266489917
	h ~= u32(a2 + 47) * 668265263
	h ~= u32(u64(imm)) ~ u32(u64(imm) >> 32)
	h ~= h >> 16
	h *= 0x85ebca6b
	return h & (GVN_BUCKETS - 1)
}

eg_lookup_or_insert_pure :: proc "contextless" (eg: ^EGraph, op: Opcode, a0, a1, a2: i16, imm: i64, def_blk: i16) -> (i16, bool) {
	// Canonicalize commutative operands for GVN
	ca0, ca1 := a0, a1
	if op == .Iadd || op == .Imul || op == .Band || op == .Bor || op == .Bxor || op == .IcmpEq {
		if ca1 >= 0 && (ca0 < 0 || ca1 < ca0) {
			ca0, ca1 = ca1, ca0
		}
	}

	h := gvn_hash(op, ca0, ca1, a2, imm)
	for step in 0..<GVN_BUCKETS {
		slot := (int(h) + step) & (GVN_BUCKETS - 1)
		ent := &eg.gvn[slot]
		if !ent.active {
			// Insert new pure e-node
			id := eg.num_nodes
			if id >= MAX_ENODES { return 0, false }
			eg.num_nodes += 1
			n := &eg.nodes[id]
			n.kind = .Pure
			n.op = op
			n.args = {ca0, ca1, a2}
			n.imm = imm
			n.left = -1
			n.right = -1
			n.def_blk = def_blk
			n.cost = op_cost(op)
			if ca0 >= 0 { n.cost += eg.nodes[ca0].cost }
			if ca1 >= 0 { n.cost += eg.nodes[ca1].cost }
			if a2 >= 0 { n.cost += eg.nodes[a2].cost }
			n.best_id = id
			n.has_best = true
			n.is_const = (op == .Iconst)
			n.const_v = imm

			ent.key_op = op
			ent.a0 = ca0
			ent.a1 = ca1
			ent.a2 = a2
			ent.imm = imm
			ent.node_id = id
			ent.scope_lv = eg.scope_depth
			ent.active = true
			if eg.scope_top < MAX_ENODES {
				eg.scope_stack[eg.scope_top] = i16(slot)
				eg.scope_top += 1
			}
			return id, false
		}
		if ent.key_op == op && ent.a0 == ca0 && ent.a1 == ca1 && ent.a2 == a2 && ent.imm == imm {
			eg.gvn_hits += 1
			return ent.node_id, true
		}
	}
	return 0, false
}

eg_union :: proc "contextless" (eg: ^EGraph, a: i16, b: i16) -> i16 {
	if a == b { return a }
	id := eg.num_nodes
	if id >= MAX_ENODES { return a }
	eg.num_nodes += 1
	n := &eg.nodes[id]
	n.kind = .Union
	n.op = .Nop
	n.left = a
	n.right = b
	n.def_blk = eg.nodes[a].def_blk

	// Pick lower-cost child eagerly (acyclic e-graph invariant!)
	ca := eg.nodes[a].cost
	cb := eg.nodes[b].cost
	if cb < ca {
		n.cost = cb
		n.best_id = eg.nodes[b].best_id
		n.def_blk = eg.nodes[b].def_blk
	} else {
		n.cost = ca
		n.best_id = eg.nodes[a].best_id
	}
	n.has_best = true

	// Propagate constant knowledge across Union
	if eg.nodes[b].is_const {
		n.is_const = true
		n.const_v = eg.nodes[b].const_v
	} else if eg.nodes[a].is_const {
		n.is_const = true
		n.const_v = eg.nodes[a].const_v
	} else {
		n.is_const = false
	}

	eg.unions_made += 1
	return id
}
