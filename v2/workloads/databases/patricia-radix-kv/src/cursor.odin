package patricia

MAX_STACK :: 512

CursorFrame :: struct {
	node_ref: i32,
	next_dir: u8,
}

RadixCursor :: struct {
	arena: ^TrieArena,
	stack: [MAX_STACK]CursorFrame,
	sp:    i32,
	valid: bool,
	leaf:  i32,
}

descend_leftmost :: proc "contextless" (c: ^RadixCursor, node_ref: i32) -> bool {
	cur := node_ref
	for cur > 0 {
		if c.sp >= MAX_STACK {
			c.valid = false
			return false
		}
		c.stack[c.sp] = CursorFrame{node_ref = cur, next_dir = 1}
		c.sp += 1
		n := &c.arena.nodes[u32(cur - 1)]
		cur = n.child[0]
	}
	if cur < 0 {
		c.leaf = cur
		c.valid = true
		return true
	}
	c.valid = false
	return false
}

// Seek to the first leaf with key >= target (using prefix-skip bit navigation)
cursor_seek_ge :: proc "contextless" (c: ^RadixCursor, a: ^TrieArena, target: []u8) -> bool {
	c.arena = a
	c.sp = 0
	c.valid = false
	if a.root == NODE_EMPTY {
		return false
	}

	// Descend using target bits to locate the subtree leaf sharing longest prefix
	cur := a.root
	for cur > 0 {
		if c.sp >= MAX_STACK {
			return false
		}
		n := &a.nodes[u32(cur - 1)]
		dir := test_disc(target, n.disc_pos)
		c.stack[c.sp] = CursorFrame{node_ref = cur, next_dir = u8(dir + 1)}
		c.sp += 1
		cur = n.child[dir]
	}

	// Compare target against reached leaf; if leaf < target, find divergence point!
	lkey := leaf_key(a, cur)
	eq, disc_pos, target_dir := first_mismatch_disc(target, lkey)
	if eq || target_dir == 0 {
		// leaf >= target: check if there's an even smaller leaf >= target in an earlier branch
		// Actually wait: since all leaves in subtree share common prefix up to the lowest internal node
		// above the mismatch disc_pos, the leftmost leaf under the node where disc_pos diverges is >= target!
		// Re-walk cleanly to find highest node with n.disc_pos > disc_pos
		c.sp = 0
		p := a.root
		for p > 0 {
			n := &a.nodes[u32(p - 1)]
			if n.disc_pos > disc_pos {
				return descend_leftmost(c, p)
			}
			dir := test_disc(target, n.disc_pos)
			c.stack[c.sp] = CursorFrame{node_ref = p, next_dir = u8(dir + 1)}
			c.sp += 1
			p = n.child[dir]
		}
		c.leaf = p
		c.valid = true
		return true
	}

	// target > leaf: backtrack stack up to highest node where we went left (next_dir == 1) and whose disc_pos > disc_pos?
	// Specifically, find the divergence point disc_pos along the path; since target_dir == 1,
	// everything under the subtree at disc_pos is < target, so advance past that subtree!
	for c.sp > 0 {
		top := c.stack[c.sp - 1]
		n := &a.nodes[u32(top.node_ref - 1)]
		if n.disc_pos < disc_pos && top.next_dir == 1 {
			c.stack[c.sp - 1].next_dir = 2
			return descend_leftmost(c, n.child[1])
		}
		if n.disc_pos > disc_pos {
			// This subtree lies entirely < target since target_dir == 1, keep popping
			c.sp -= 1
			continue
		}
		c.sp -= 1
	}
	c.valid = false
	return false
}

cursor_next :: proc "contextless" (c: ^RadixCursor) -> bool {
	if !c.valid {
		return false
	}
	for c.sp > 0 {
		top := &c.stack[c.sp - 1]
		if top.next_dir == 1 {
			top.next_dir = 2
			n := &c.arena.nodes[u32(top.node_ref - 1)]
			return descend_leftmost(c, n.child[1])
		}
		c.sp -= 1
	}
	c.valid = false
	return false
}

has_prefix :: proc "contextless" (key: []u8, prefix: []u8) -> bool {
	if len(key) < len(prefix) {
		return false
	}
	for i := 0; i < len(prefix); i += 1 {
		if key[i] != prefix[i] {
			return false
		}
	}
	return true
}
