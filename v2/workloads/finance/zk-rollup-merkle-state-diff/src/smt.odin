package main

TREE_DEPTH :: 32
MAX_SMT_NODES :: 32768
MAX_ACCOUNTS :: 512

AccountLeaf :: struct {
	active:         bool,
	account_id:     u32,
	pubkey:         u128,
	balance:        u64,
	nonce:          u64,
	token_balances: [4]u64,
	last_batch:     u32,
}

SmtNode :: struct {
	hash:  Hash256,
	left:  i32, // -1 means default zero subtree at that level
	right: i32,
}

SmtProof :: struct {
	siblings: [TREE_DEPTH]Hash256,
}

SparseMerkleTree :: struct {
	zero_hashes: [TREE_DEPTH + 1]Hash256,
	nodes:       [MAX_SMT_NODES]SmtNode,
	node_count:  i32,
	root_idx:    i32,
	root:        Hash256,
	accounts:    [MAX_ACCOUNTS]AccountLeaf,
}

smt_init :: proc "contextless" (t: ^SparseMerkleTree) {
	t.node_count = 0
	t.root_idx = -1
	for i in 0..<MAX_ACCOUNTS {
		t.accounts[i] = AccountLeaf{}
	}
	// Level 0 = empty leaf hash
	empty_words := [4]u32{0x454D5054, 0x595F4C45, 0x41465F30, 0}
	t.zero_hashes[0] = blake2s_words(empty_words[:], 0x4C454146)
	for d in 0..<TREE_DEPTH {
		t.zero_hashes[d + 1] = blake2s_pair(t.zero_hashes[d], t.zero_hashes[d])
	}
	t.root = t.zero_hashes[TREE_DEPTH]
}

hash_account_leaf :: proc "contextless" (acc: ^AccountLeaf) -> Hash256 {
	if !acc.active {
		empty_words := [4]u32{0x454D5054, 0x595F4C45, 0x41465F30, 0}
		return blake2s_words(empty_words[:], 0x4C454146)
	}
	words: [16]u32
	words[0] = acc.account_id
	words[1] = u32(acc.pubkey)
	words[2] = u32(acc.pubkey >> 32)
	words[3] = u32(acc.pubkey >> 64)
	words[4] = u32(acc.pubkey >> 96)
	words[5] = u32(acc.balance)
	words[6] = u32(acc.balance >> 32)
	words[7] = u32(acc.nonce)
	words[8] = u32(acc.nonce >> 32)
	words[9] = u32(acc.token_balances[0])
	words[10] = u32(acc.token_balances[1])
	words[11] = u32(acc.token_balances[2])
	words[12] = u32(acc.token_balances[3])
	words[13] = acc.last_batch
	words[14] = u32(acc.token_balances[0] >> 32)
	words[15] = u32(acc.token_balances[1] >> 32)
	return blake2s_words(words[:], 0x41434354)
}

smt_alloc_node :: proc "contextless" (t: ^SparseMerkleTree, level: int) -> i32 {
	if t.node_count >= MAX_SMT_NODES {
		return -1
	}
	idx := t.node_count
	t.node_count += 1
	t.nodes[idx] = SmtNode{
		hash  = t.zero_hashes[level],
		left  = -1,
		right = -1,
	}
	return idx
}

smt_node_hash :: #force_inline proc "contextless" (t: ^SparseMerkleTree, idx: i32, level: int) -> Hash256 {
	if idx < 0 {
		return t.zero_hashes[level]
	}
	return t.nodes[idx].hash
}

smt_update_account :: proc "contextless" (t: ^SparseMerkleTree, acc: AccountLeaf) -> (Hash256, bool) {
	if acc.account_id >= MAX_ACCOUNTS {
		return t.root, false
	}
	t.accounts[acc.account_id] = acc
	leaf_hash := hash_account_leaf(&t.accounts[acc.account_id])

	if t.root_idx < 0 {
		t.root_idx = smt_alloc_node(t, TREE_DEPTH)
		if t.root_idx < 0 { return t.root, false }
	}

	path_nodes: [TREE_DEPTH + 1]i32
	path_dirs:  [TREE_DEPTH]u32
	cur := t.root_idx
	path_nodes[TREE_DEPTH] = cur

	// Descend from depth TREE_DEPTH down to 1
	for lvl := TREE_DEPTH; lvl >= 1; lvl -= 1 {
		bit := (acc.account_id >> u32(lvl - 1)) & 1
		path_dirs[lvl - 1] = bit
		next := bit == 0 ? t.nodes[cur].left : t.nodes[cur].right
		if next < 0 {
			next = smt_alloc_node(t, lvl - 1)
			if next < 0 { return t.root, false }
			if bit == 0 {
				t.nodes[cur].left = next
			} else {
				t.nodes[cur].right = next
			}
		}
		path_nodes[lvl - 1] = next
		cur = next
	}

	// Set leaf hash at level 0
	t.nodes[path_nodes[0]].hash = leaf_hash

	// Recompute hashes bottom-up through all 32 levels
	for lvl := 1; lvl <= TREE_DEPTH; lvl += 1 {
		nidx := path_nodes[lvl]
		lh := smt_node_hash(t, t.nodes[nidx].left, lvl - 1)
		rh := smt_node_hash(t, t.nodes[nidx].right, lvl - 1)
		t.nodes[nidx].hash = blake2s_pair(lh, rh)
	}

	t.root = t.nodes[t.root_idx].hash
	return t.root, true
}

smt_build_proof :: proc "contextless" (t: ^SparseMerkleTree, account_id: u32, proof: ^SmtProof) {
	cur := t.root_idx
	for lvl := TREE_DEPTH; lvl >= 1; lvl -= 1 {
		if cur < 0 {
			proof.siblings[lvl - 1] = t.zero_hashes[lvl - 1]
			continue
		}
		bit := (account_id >> u32(lvl - 1)) & 1
		if bit == 0 {
			proof.siblings[lvl - 1] = smt_node_hash(t, t.nodes[cur].right, lvl - 1)
			cur = t.nodes[cur].left
		} else {
			proof.siblings[lvl - 1] = smt_node_hash(t, t.nodes[cur].left, lvl - 1)
			cur = t.nodes[cur].right
		}
	}
}

smt_verify_proof :: proc "contextless" (root: Hash256, account_id: u32, leaf_hash: Hash256, proof: ^SmtProof) -> bool {
	cur := leaf_hash
	for lvl := 0; lvl < TREE_DEPTH; lvl += 1 {
		bit := (account_id >> u32(lvl)) & 1
		if bit == 0 {
			cur = blake2s_pair(cur, proof.siblings[lvl])
		} else {
			cur = blake2s_pair(proof.siblings[lvl], cur)
		}
	}
	return hash_equal(cur, root)
}
