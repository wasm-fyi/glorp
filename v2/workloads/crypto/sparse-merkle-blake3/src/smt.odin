package main

SMT_DEPTH    :: 256
NODE_CAP     :: 8192
MAP_CAP      :: 16384 // power of 2 >= 2 * NODE_CAP
MAX_MP_KEYS  :: 32
MAX_MP_SIBS  :: 2048

Hash32 :: [32]u8

SmtNode :: struct {
	hash:    Hash32,
	left:    Hash32,
	right:   Hash32,
	key:     Hash32,
	val:     Hash32,
	is_leaf: bool,
}

SmtProof :: struct {
	siblings: [SMT_DEPTH]Hash32,
	non_zero: [4]u64, // 256-bit bitmask of which siblings differ from zero_hashes[depth]
}

SmtMultiProof :: struct {
	num_keys:   int,
	keys:       [MAX_MP_KEYS]Hash32,
	vals:       [MAX_MP_KEYS]Hash32,
	num_sibs:   int,
	sib_hashes: [MAX_MP_SIBS]Hash32,
	// Compact per-step op emitted during bottom-up traversal (0=zero_hash, 2=explicit sibling)
	ops:        [MAX_MP_KEYS * SMT_DEPTH]u8,
	num_ops:    int,
}

SmtTree :: struct {
	root:        Hash32,
	zero_hashes: [SMT_DEPTH + 1]Hash32,
	nodes:       [NODE_CAP]SmtNode,
	node_count:  int,
	buckets:     [MAP_CAP]int, // 0 = empty, else index+1 into nodes
}

g_tree: SmtTree
g_mp_proofs: [MAX_MP_KEYS]SmtProof

hash_eq :: #force_inline proc "contextless" (a, b: Hash32) -> bool {
	diff := u64(0)
	for i := 0; i < 4; i += 1 {
		va := u64(a[i*8]) | (u64(a[i*8+1]) << 8) | (u64(a[i*8+2]) << 16) | (u64(a[i*8+3]) << 24) |
		      (u64(a[i*8+4]) << 32) | (u64(a[i*8+5]) << 40) | (u64(a[i*8+6]) << 48) | (u64(a[i*8+7]) << 56)
		vb := u64(b[i*8]) | (u64(b[i*8+1]) << 8) | (u64(b[i*8+2]) << 16) | (u64(b[i*8+3]) << 24) |
		      (u64(b[i*8+4]) << 32) | (u64(b[i*8+5]) << 40) | (u64(b[i*8+6]) << 48) | (u64(b[i*8+7]) << 56)
		diff |= va ~ vb
	}
	return diff == 0
}

is_zero_hash :: #force_inline proc "contextless" (h: Hash32) -> bool {
	z: Hash32
	return hash_eq(h, z)
}

// Get bit at depth d (0 = MSB of key[0], 255 = LSB of key[31])
key_bit :: #force_inline proc "contextless" (key: Hash32, depth: int) -> int {
	byte_idx := depth >> 3
	bit_idx := 7 - (depth & 7)
	return int((key[byte_idx] >> u8(bit_idx)) & 1)
}

hash_bucket_idx :: #force_inline proc "contextless" (h: Hash32) -> u32 {
	v := u64(h[0]) | (u64(h[1]) << 8) | (u64(h[2]) << 16) | (u64(h[3]) << 24) |
	     (u64(h[4]) << 32) | (u64(h[5]) << 40) | (u64(h[6]) << 48) | (u64(h[7]) << 56)
	v ~= v >> 33
	v *= 0xff51afd7ed558ccd
	v ~= v >> 33
	return u32(v) & (MAP_CAP - 1)
}

// Multi-value lookup returning (node_index, found)
smt_find_node :: proc "contextless" (t: ^SmtTree, h: Hash32) -> (int, bool) {
	idx := hash_bucket_idx(h)
	for step := 0; step < MAP_CAP; step += 1 {
		slot := t.buckets[idx]
		if slot == 0 {
			return -1, false
		}
		ni := slot - 1
		if hash_eq(t.nodes[ni].hash, h) {
			return ni, true
		}
		idx = (idx + 1) & (MAP_CAP - 1)
	}
	return -1, false
}

smt_put_node :: proc "contextless" (t: ^SmtTree, node: SmtNode) {
	if _, found := smt_find_node(t, node.hash); found {
		return
	}
	if t.node_count >= NODE_CAP {
		return
	}
	ni := t.node_count
	t.nodes[ni] = node
	t.node_count += 1

	idx := hash_bucket_idx(node.hash)
	for step := 0; step < MAP_CAP; step += 1 {
		if t.buckets[idx] == 0 {
			t.buckets[idx] = ni + 1
			return
		}
		idx = (idx + 1) & (MAP_CAP - 1)
	}
}

smt_init :: proc "contextless" (t: ^SmtTree) {
	t.node_count = 0
	for i := 0; i < MAP_CAP; i += 1 {
		t.buckets[i] = 0
	}
	// zero_hashes[256] is empty leaf (32 zero bytes); zero_hashes[d] = H(zero_hashes[d+1], zero_hashes[d+1])
	t.zero_hashes[SMT_DEPTH] = Hash32{}
	for d := SMT_DEPTH - 1; d >= 0; d -= 1 {
		t.zero_hashes[d] = blake3_hash_node(t.zero_hashes[d + 1], t.zero_hashes[d + 1])
	}
	t.root = t.zero_hashes[0]
}

// Retrieve value for key and existence flag via multi-value return
smt_get :: proc "contextless" (t: ^SmtTree, key: Hash32) -> (Hash32, bool) {
	cur := t.root
	for d := 0; d < SMT_DEPTH; d += 1 {
		if hash_eq(cur, t.zero_hashes[d]) {
			return Hash32{}, false
		}
		ni, ok := smt_find_node(t, cur)
		if !ok {
			return Hash32{}, false
		}
		node := t.nodes[ni]
		if node.is_leaf {
			if hash_eq(node.key, key) {
				return node.val, true
			}
			return Hash32{}, false
		}
		if key_bit(key, d) == 0 {
			cur = node.left
		} else {
			cur = node.right
		}
	}
	ni, ok := smt_find_node(t, cur)
	if ok && t.nodes[ni].is_leaf && hash_eq(t.nodes[ni].key, key) {
		return t.nodes[ni].val, true
	}
	return Hash32{}, false
}

// Update or delete (when val is all zeros) a 256-bit key in O(256) hashes
smt_update :: proc "contextless" (t: ^SmtTree, key, val: Hash32) -> Hash32 {
	path_sibs: [SMT_DEPTH]Hash32
	cur := t.root

	// Walk down collecting sibling hashes at every level
	for d := 0; d < SMT_DEPTH; d += 1 {
		if hash_eq(cur, t.zero_hashes[d]) {
			path_sibs[d] = t.zero_hashes[d + 1]
			cur = t.zero_hashes[d + 1]
		} else {
			ni, ok := smt_find_node(t, cur)
			if !ok {
				path_sibs[d] = t.zero_hashes[d + 1]
				cur = t.zero_hashes[d + 1]
			} else {
				node := t.nodes[ni]
				if key_bit(key, d) == 0 {
					path_sibs[d] = node.right
					cur = node.left
				} else {
					path_sibs[d] = node.left
					cur = node.right
				}
			}
		}
	}

	// Bottom-up recomputation using default-zero shortcut
	if is_zero_hash(val) {
		cur = t.zero_hashes[SMT_DEPTH]
	} else {
		cur = blake3_hash_leaf(key, val)
		smt_put_node(t, SmtNode{
			hash = cur,
			key = key,
			val = val,
			is_leaf = true,
		})
	}

	for d := SMT_DEPTH - 1; d >= 0; d -= 1 {
		sib := path_sibs[d]
		var_left, var_right: Hash32
		if key_bit(key, d) == 0 {
			var_left = cur
			var_right = sib
		} else {
			var_left = sib
			var_right = cur
		}
		if hash_eq(var_left, t.zero_hashes[d + 1]) && hash_eq(var_right, t.zero_hashes[d + 1]) {
			cur = t.zero_hashes[d]
		} else {
			parent_h := blake3_hash_node(var_left, var_right)
			smt_put_node(t, SmtNode{
				hash = parent_h,
				left = var_left,
				right = var_right,
				is_leaf = false,
			})
			cur = parent_h
		}
	}

	t.root = cur
	return cur
}

// Generate compressed Merkle proof (omitting default-zero siblings via bitmask)
smt_prove :: proc "contextless" (t: ^SmtTree, key: Hash32, proof: ^SmtProof) -> (Hash32, bool) {
	proof.non_zero = {}
	cur := t.root
	for d := 0; d < SMT_DEPTH; d += 1 {
		if hash_eq(cur, t.zero_hashes[d]) {
			cur = t.zero_hashes[d + 1]
			// sibling is zero_hashes[d+1], leave non_zero bit cleared
		} else {
			ni, ok := smt_find_node(t, cur)
			if !ok {
				cur = t.zero_hashes[d + 1]
			} else {
				node := t.nodes[ni]
				sib: Hash32
				if key_bit(key, d) == 0 {
					sib = node.right
					cur = node.left
				} else {
					sib = node.left
					cur = node.right
				}
				if !hash_eq(sib, t.zero_hashes[d + 1]) {
					proof.siblings[d] = sib
					proof.non_zero[d >> 6] |= u64(1) << u64(d & 63)
				}
			}
		}
	}

	if hash_eq(cur, t.zero_hashes[SMT_DEPTH]) {
		return Hash32{}, false
	}
	ni, ok := smt_find_node(t, cur)
	if ok && t.nodes[ni].is_leaf && hash_eq(t.nodes[ni].key, key) {
		return t.nodes[ni].val, true
	}
	return Hash32{}, false
}

// Verify inclusion (included=true) or non-inclusion (included=false) against root
smt_verify :: proc "contextless" (
	t: ^SmtTree,
	root, key, val: Hash32,
	included: bool,
	proof: ^SmtProof,
) -> bool {
	cur := included ? blake3_hash_leaf(key, val) : t.zero_hashes[SMT_DEPTH]
	for d := SMT_DEPTH - 1; d >= 0; d -= 1 {
		sib: Hash32
		if (proof.non_zero[d >> 6] & (u64(1) << u64(d & 63))) != 0 {
			sib = proof.siblings[d]
		} else {
			sib = t.zero_hashes[d + 1]
		}
		var_left, var_right: Hash32
		if key_bit(key, d) == 0 {
			var_left = cur
			var_right = sib
		} else {
			var_left = sib
			var_right = cur
		}
		if hash_eq(var_left, t.zero_hashes[d + 1]) && hash_eq(var_right, t.zero_hashes[d + 1]) {
			cur = t.zero_hashes[d]
		} else {
			cur = blake3_hash_node(var_left, var_right)
		}
	}
	return hash_eq(cur, root)
}

key_less :: #force_inline proc "contextless" (a, b: Hash32) -> bool {
	for i := 0; i < 32; i += 1 {
		if a[i] != b[i] {
			return a[i] < b[i]
		}
	}
	return false
}

common_prefix_len :: #force_inline proc "contextless" (a, b: Hash32) -> int {
	for d := 0; d < SMT_DEPTH; d += 1 {
		if key_bit(a, d) != key_bit(b, d) {
			return d
		}
	}
	return SMT_DEPTH
}

// Build deduplicated multi-proof for a batch of keys via bottom-up peer merging
smt_build_multiproof :: proc "contextless" (
	t: ^SmtTree,
	in_keys: []Hash32,
	mp: ^SmtMultiProof,
) -> int {
	n := len(in_keys)
	if n > MAX_MP_KEYS {
		n = MAX_MP_KEYS
	}
	mp.num_keys = n
	mp.num_sibs = 0
	mp.num_ops = 0

	for i := 0; i < n; i += 1 {
		mp.keys[i] = in_keys[i]
	}
	// Insertion sort keys lexicographically so common prefixes sit adjacent
	for i := 1; i < n; i += 1 {
		k := mp.keys[i]
		j := i - 1
		for j >= 0 && key_less(k, mp.keys[j]) {
			mp.keys[j + 1] = mp.keys[j]
			j -= 1
		}
		mp.keys[j + 1] = k
	}

	active: [MAX_MP_KEYS]bool
	for i := 0; i < n; i += 1 {
		v, ok := smt_prove(t, mp.keys[i], &g_mp_proofs[i])
		mp.vals[i] = ok ? v : Hash32{}
		active[i] = true
	}

	for d := SMT_DEPTH - 1; d >= 0; d -= 1 {
		i := 0
		for i < n {
			if !active[i] {
				i += 1
				continue
			}
			j := i + 1
			for j < n && !active[j] {
				j += 1
			}
			if j < n && common_prefix_len(mp.keys[i], mp.keys[j]) == d {
				active[j] = false
				i = j + 1
				continue
			}
			is_nz := (g_mp_proofs[i].non_zero[d >> 6] & (u64(1) << u64(d & 63))) != 0
			if is_nz {
				mp.ops[mp.num_ops] = 2
				mp.num_ops += 1
				if mp.num_sibs < MAX_MP_SIBS {
					mp.sib_hashes[mp.num_sibs] = g_mp_proofs[i].siblings[d]
					mp.num_sibs += 1
				}
			} else {
				mp.ops[mp.num_ops] = 0
				mp.num_ops += 1
			}
			i += 1
		}
	}
	return mp.num_sibs
}

// Verify multi-proof bottom-up, validating peer-shared branch consistency and returning (ok, explicit_sib_count)
smt_verify_multiproof :: proc "contextless" (
	t: ^SmtTree,
	root: Hash32,
	mp: ^SmtMultiProof,
) -> (bool, u32) {
	n := mp.num_keys
	if n == 0 {
		return true, 0
	}

	cur_hashes: [MAX_MP_KEYS]Hash32
	active: [MAX_MP_KEYS]bool
	for i := 0; i < n; i += 1 {
		if is_zero_hash(mp.vals[i]) {
			cur_hashes[i] = t.zero_hashes[SMT_DEPTH]
		} else {
			cur_hashes[i] = blake3_hash_leaf(mp.keys[i], mp.vals[i])
		}
		active[i] = true
	}

	op_cursor := 0
	sib_cursor := 0

	for d := SMT_DEPTH - 1; d >= 0; d -= 1 {
		i := 0
		for i < n {
			if !active[i] {
				i += 1
				continue
			}
			j := i + 1
			for j < n && !active[j] {
				j += 1
			}
			if j < n && common_prefix_len(mp.keys[i], mp.keys[j]) == d {
				left_h := cur_hashes[i]
				right_h := cur_hashes[j]
				var_p: Hash32
				if hash_eq(left_h, t.zero_hashes[d + 1]) && hash_eq(right_h, t.zero_hashes[d + 1]) {
					var_p = t.zero_hashes[d]
				} else {
					var_p = blake3_hash_node(left_h, right_h)
				}
				cur_hashes[i] = var_p
				active[j] = false
				i = j + 1
				continue
			}

			if op_cursor >= mp.num_ops {
				return false, 0
			}
			op := mp.ops[op_cursor]
			op_cursor += 1

			sib: Hash32
			if op == 2 {
				if sib_cursor >= mp.num_sibs {
					return false, 0
				}
				sib = mp.sib_hashes[sib_cursor]
				sib_cursor += 1
			} else {
				sib = t.zero_hashes[d + 1]
			}

			var_left, var_right: Hash32
			if key_bit(mp.keys[i], d) == 0 {
				var_left = cur_hashes[i]
				var_right = sib
			} else {
				var_left = sib
				var_right = cur_hashes[i]
			}
			if hash_eq(var_left, t.zero_hashes[d + 1]) && hash_eq(var_right, t.zero_hashes[d + 1]) {
				cur_hashes[i] = t.zero_hashes[d]
			} else {
				cur_hashes[i] = blake3_hash_node(var_left, var_right)
			}
			i += 1
		}
	}

	if op_cursor != mp.num_ops || sib_cursor != mp.num_sibs {
		return false, 0
	}
	return hash_eq(cur_hashes[0], root), u32(sib_cursor)
}
