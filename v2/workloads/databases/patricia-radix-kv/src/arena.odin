package patricia

MAX_NODES :: 8192
MAX_LEAVES :: 8192
KEY_ARENA_BYTES :: 512 * 1024
MAX_KEY_LEN :: 64

// Child reference encoding:
//   0          => empty
//   > 0        => internal node index (id - 1)
//   < 0        => leaf index (-id - 1)
NODE_EMPTY :: i32(0)

InternalNode :: struct {
	disc_pos: u16, // bit_idx * 2 + (is_len_split ? 0 : 1)
	child:    [2]i32,
}

LeafEntry :: struct {
	key_off: u32,
	key_len: u16,
	active:  u16,
	value:   u64,
}

TrieArena :: struct {
	nodes:      [MAX_NODES]InternalNode,
	leaves:     [MAX_LEAVES]LeafEntry,
	key_buf:    [KEY_ARENA_BYTES]u8,
	num_nodes:  u32,
	num_leaves: u32,
	key_used:   u32,
	root:       i32,
	live_count: u32,
}

g_arena: TrieArena

arena_reset :: proc "contextless" (a: ^TrieArena) {
	a.num_nodes = 0
	a.num_leaves = 0
	a.key_used = 0
	a.root = NODE_EMPTY
	a.live_count = 0
}

alloc_leaf :: proc "contextless" (a: ^TrieArena, key: []u8, val: u64) -> i32 {
	if a.num_leaves >= MAX_LEAVES || a.key_used + u32(len(key)) > KEY_ARENA_BYTES {
		return NODE_EMPTY
	}
	lidx := a.num_leaves
	a.num_leaves += 1
	off := a.key_used
	for i := 0; i < len(key); i += 1 {
		a.key_buf[off + u32(i)] = key[i]
	}
	a.key_used += u32(len(key))
	a.leaves[lidx] = LeafEntry{
		key_off = off,
		key_len = u16(len(key)),
		active  = 1,
		value   = val,
	}
	a.live_count += 1
	return -i32(lidx) - 1
}

alloc_internal :: proc "contextless" (a: ^TrieArena, disc_pos: u16, left: i32, right: i32) -> i32 {
	if a.num_nodes >= MAX_NODES {
		return NODE_EMPTY
	}
	nidx := a.num_nodes
	a.num_nodes += 1
	a.nodes[nidx] = InternalNode{
		disc_pos = disc_pos,
		child    = {left, right},
	}
	return i32(nidx) + 1
}

leaf_key :: proc "contextless" (a: ^TrieArena, leaf_ref: i32) -> []u8 {
	lidx := u32(-leaf_ref - 1)
	l := &a.leaves[lidx]
	return a.key_buf[l.key_off : l.key_off + u32(l.key_len)]
}
