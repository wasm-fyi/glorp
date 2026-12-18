package main

MAX_BLOCKS :: 128
MAX_SUCCS :: 4
MAX_PREDS :: 8
MAX_INSNS :: 768
MAX_VARS :: 192
MAX_DEFS :: 256

Insn :: struct {
	def_var: i16, // -1 if no def
	use1:    i16, // -1 if unused
	use2:    i16, // -1 if unused
	def_id:  i16, // unique definition id [0..num_defs) or -1
}

Block :: struct {
	insn_start: u16,
	insn_count: u16,
	succs:      [MAX_SUCCS]u16,
	num_succs:  u8,
	preds:      [MAX_PREDS]u16,
	num_preds:  u8,
}

CFG :: struct {
	blocks:     [MAX_BLOCKS]Block,
	num_blocks: int,
	insns:      [MAX_INSNS]Insn,
	num_insns:  int,
	num_vars:   int,
	num_defs:   int,
	postorder:  [MAX_BLOCKS]u16,
	rpo:        [MAX_BLOCKS]u16,
	po_len:     int,
}

cfg_reset :: proc "contextless" (c: ^CFG) {
	c.num_blocks = 0
	c.num_insns = 0
	c.num_vars = 0
	c.num_defs = 0
	c.po_len = 0
}

cfg_add_edge :: proc "contextless" (c: ^CFG, from_b, to_b: int) {
	if from_b < 0 || from_b >= c.num_blocks || to_b < 0 || to_b >= c.num_blocks {
		return
	}
	fb := &c.blocks[from_b]
	for i in 0 ..< int(fb.num_succs) {
		if int(fb.succs[i]) == to_b {
			return
		}
	}
	tb := &c.blocks[to_b]
	if int(fb.num_succs) < MAX_SUCCS && int(tb.num_preds) < MAX_PREDS {
		fb.succs[fb.num_succs] = u16(to_b)
		fb.num_succs += 1
		tb.preds[tb.num_preds] = u16(from_b)
		tb.num_preds += 1
	}
}

cfg_compute_orders :: proc "contextless" (c: ^CFG) {
	visited: [MAX_BLOCKS]bool
	stack_b: [MAX_BLOCKS]u16
	stack_idx: [MAX_BLOCKS]u8
	sp := 0
	c.po_len = 0

	if c.num_blocks == 0 {
		return
	}

	visited[0] = true
	stack_b[0] = 0
	stack_idx[0] = 0
	sp = 1

	for sp > 0 {
		top := sp - 1
		b := int(stack_b[top])
		si := int(stack_idx[top])
		if si < int(c.blocks[b].num_succs) {
			stack_idx[top] += 1
			nxt := int(c.blocks[b].succs[si])
			if !visited[nxt] {
				visited[nxt] = true
				stack_b[sp] = u16(nxt)
				stack_idx[sp] = 0
				sp += 1
			}
		} else {
			c.postorder[c.po_len] = u16(b)
			c.po_len += 1
			sp -= 1
		}
	}

	for i in 0 ..< c.po_len {
		c.rpo[i] = c.postorder[c.po_len - 1 - i]
	}
}

splitmix64 :: #force_inline proc "contextless" (s: ^u64) -> u64 {
	s^ += 0x9e3779b97f4a7c15
	z := s^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

cfg_generate :: proc "contextless" (c: ^CFG, num_blocks, num_vars: int, seed: u64) {
	cfg_reset(c)
	c.num_blocks = num_blocks
	c.num_vars = num_vars
	rng := seed

	for b in 0 ..< num_blocks {
		c.blocks[b].num_succs = 0
		c.blocks[b].num_preds = 0
		c.blocks[b].insn_start = u16(c.num_insns)

		cnt := 3 + int(splitmix64(&rng) % 4)
		if c.num_insns + cnt > MAX_INSNS {
			cnt = MAX_INSNS - c.num_insns
		}
		c.blocks[b].insn_count = u16(cnt)

		for k in 0 ..< cnt {
			ins := &c.insns[c.num_insns]
			c.num_insns += 1

			// Use variables with locality + global live-through pressure
			u1 := int(splitmix64(&rng) % u64(num_vars))
			u2 := -1
			if (splitmix64(&rng) & 3) != 0 {
				u2 = int(splitmix64(&rng) % u64(num_vars))
			}
			ins.use1 = i16(u1)
			ins.use2 = i16(u2)

			if c.num_defs < MAX_DEFS && (k < cnt - 1 || (b & 1) == 0) {
				dv := int(splitmix64(&rng) % u64(num_vars))
				ins.def_var = i16(dv)
				ins.def_id = i16(c.num_defs)
				c.num_defs += 1
			} else {
				ins.def_var = -1
				ins.def_id = -1
			}
		}
	}

	// Build reducible + nested-loop + diamond CFG edges
	for b in 0 ..< num_blocks - 1 {
		r := splitmix64(&rng)
		// Fallthrough / forward edge
		cfg_add_edge(c, b, b + 1)

		// Branch / diamond jump
		if (r & 3) != 0 && b + 2 < num_blocks {
			skip := 2 + int((r >> 4) % 4)
			if b + skip < num_blocks {
				cfg_add_edge(c, b, b + skip)
			}
		}

		// Loop backedge every ~8 blocks
		if b > 3 && (b % 7 == 0) {
			hdr := b - (2 + int((r >> 8) % 4))
			if hdr >= 0 {
				cfg_add_edge(c, b, hdr)
			}
		}
	}

	cfg_compute_orders(c)
}
