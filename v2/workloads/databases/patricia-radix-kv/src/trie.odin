package patricia

import "base:intrinsics"
import "core:simd"

test_disc :: proc "contextless" (key: []u8, disc_pos: u16) -> u32 {
	bit_idx := u32(disc_pos >> 1)
	is_len_split := (disc_pos & 1) == 0
	key_bits := u32(len(key)) * 8
	if is_len_split {
		return 1 if key_bits > bit_idx else 0
	}
	if bit_idx >= key_bits {
		return 0
	}
	byte_val := key[bit_idx >> 3]
	shift := 7 - (bit_idx & 7)
	return u32((byte_val >> shift) & 1)
}

// SIMD128-accelerated prefix mismatch discovery.
// Returns (equal, disc_pos, new_key_dir) where new_key_dir is 0 if a < b, 1 if a > b.
first_mismatch_disc :: proc "contextless" (a: []u8, b: []u8) -> (bool, u16, u32) {
	min_len := len(a) if len(a) < len(b) else len(b)
	i := 0

	// Compare 16 bytes at a time via SIMD128
	for i + 16 <= min_len {
		va := intrinsics.unaligned_load((^#simd[16]u8)(&a[i]))
		vb := intrinsics.unaligned_load((^#simd[16]u8)(&b[i]))
		neq := simd.lanes_ne(va, vb)
		mask := u32(transmute(u16)simd.extract_msbs(neq))
		if mask != 0 {
			lane := int(intrinsics.count_trailing_zeros(mask))
			byte_pos := i + lane
			diff := a[byte_pos] ~ b[byte_pos]
			b_bit := u32(intrinsics.count_leading_zeros(u8(diff)))
			disc := u16((u32(byte_pos) * 8 + b_bit) * 2 + 1)
			dir := u32(1) if a[byte_pos] > b[byte_pos] else u32(0)
			return false, disc, dir
		}
		i += 16
	}

	for i < min_len {
		if a[i] != b[i] {
			diff := a[i] ~ b[i]
			b_bit := u32(intrinsics.count_leading_zeros(u8(diff)))
			disc := u16((u32(i) * 8 + b_bit) * 2 + 1)
			dir := u32(1) if a[i] > b[i] else u32(0)
			return false, disc, dir
		}
		i += 1
	}

	if len(a) == len(b) {
		return true, 0, 0
	}
	disc := u16(u32(min_len) * 8 * 2)
	dir := u32(1) if len(a) > len(b) else u32(0)
	return false, disc, dir
}

keys_equal :: proc "contextless" (a: []u8, b: []u8) -> bool {
	if len(a) != len(b) {
		return false
	}
	eq, _, _ := first_mismatch_disc(a, b)
	return eq
}

keys_compare :: proc "contextless" (a: []u8, b: []u8) -> i32 {
	eq, _, dir := first_mismatch_disc(a, b)
	if eq {
		return 0
	}
	return 1 if dir == 1 else -1
}

trie_get :: proc "contextless" (a: ^TrieArena, key: []u8) -> (u64, bool) {
	cur := a.root
	if cur == NODE_EMPTY {
		return 0, false
	}
	for cur > 0 {
		n := &a.nodes[u32(cur - 1)]
		dir := test_disc(key, n.disc_pos)
		cur = n.child[dir]
	}
	if cur == NODE_EMPTY {
		return 0, false
	}
	lkey := leaf_key(a, cur)
	if keys_equal(key, lkey) {
		lidx := u32(-cur - 1)
		if a.leaves[lidx].active != 0 {
			return a.leaves[lidx].value, true
		}
	}
	return 0, false
}

trie_insert :: proc "contextless" (a: ^TrieArena, key: []u8, val: u64) -> bool {
	if a.root == NODE_EMPTY {
		leaf := alloc_leaf(a, key, val)
		if leaf == NODE_EMPTY {
			return false
		}
		a.root = leaf
		return true
	}

	// Walk down to best leaf
	cur := a.root
	for cur > 0 {
		n := &a.nodes[u32(cur - 1)]
		dir := test_disc(key, n.disc_pos)
		cur = n.child[dir]
	}

	lkey := leaf_key(a, cur)
	eq, disc_pos, new_dir := first_mismatch_disc(key, lkey)
	if eq {
		lidx := u32(-cur - 1)
		if a.leaves[lidx].active == 0 {
			a.leaves[lidx].active = 1
			a.live_count += 1
		}
		a.leaves[lidx].value = val
		return true
	}

	new_leaf := alloc_leaf(a, key, val)
	if new_leaf == NODE_EMPTY {
		return false
	}

	// Re-walk from root to insert internal node at strictly ordered disc_pos
	parent_ref: ^i32 = &a.root
	p := a.root
	for p > 0 {
		n := &a.nodes[u32(p - 1)]
		if n.disc_pos > disc_pos {
			break
		}
		dir := test_disc(key, n.disc_pos)
		parent_ref = &n.child[dir]
		p = n.child[dir]
	}

	left := new_leaf if new_dir == 0 else p
	right := p if new_dir == 0 else new_leaf
	new_node := alloc_internal(a, disc_pos, left, right)
	if new_node == NODE_EMPTY {
		return false
	}
	parent_ref^ = new_node
	return true
}

trie_delete :: proc "contextless" (a: ^TrieArena, key: []u8) -> bool {
	if a.root == NODE_EMPTY {
		return false
	}
	if a.root < 0 {
		if keys_equal(key, leaf_key(a, a.root)) {
			lidx := u32(-a.root - 1)
			a.leaves[lidx].active = 0
			a.live_count -= 1
			a.root = NODE_EMPTY
			return true
		}
		return false
	}

	grand_ref: ^i32 = nil
	parent_ref: ^i32 = &a.root
	cur := a.root
	last_dir := u32(0)

	for cur > 0 {
		n := &a.nodes[u32(cur - 1)]
		last_dir = test_disc(key, n.disc_pos)
		grand_ref = parent_ref
		parent_ref = &n.child[last_dir]
		cur = n.child[last_dir]
	}

	if cur == NODE_EMPTY || !keys_equal(key, leaf_key(a, cur)) {
		return false
	}

	lidx := u32(-cur - 1)
	if a.leaves[lidx].active != 0 {
		a.leaves[lidx].active = 0
		a.live_count -= 1
	}

	// Collapse parent internal node into its remaining sibling
	parent_node_ref := grand_ref^
	pnode := &a.nodes[u32(parent_node_ref - 1)]
	sibling := pnode.child[1 - last_dir]
	grand_ref^ = sibling
	return true
}
