package main

MAX_PIDS :: 1024
MAX_NODES :: 24576
BASE_CAP :: 24
DELTA_LIMIT :: 8
MAX_CONSOL :: 64

NodeKind :: enum u8 {
	BaseLeaf,
	BaseInner,
	DeltaInsert,
	DeltaDelete,
	DeltaSplit,
	DeltaIndexEntry,
}

Node :: struct {
	kind:          NodeKind,
	chain_len:     u8,
	count:         u16,
	next_node:     i32, // -1 if base node
	right_sibling: i32, // logical PID, -1 if none
	split_pid:     i32, // logical PID for DeltaSplit / DeltaIndexEntry
	key:           i64, // key for delta nodes or split_key / sep_key
	val:           u64, // value for DeltaInsert
	high_key:      i64,
	has_high:      bool,
	keys:          [BASE_CAP]i64,
	vals:          [BASE_CAP]u64,
	children:      [BASE_CAP + 1]i32, // logical PIDs for BaseInner
}

BwStats :: struct {
	cas_ops:        u32,
	consolidations: u32,
	splits:         u32,
	delta_inserts:  u32,
	delta_deletes:  u32,
	simd_probes:    u32,
}

BwTree :: struct {
	root_pid:   i32,
	next_pid:   i32,
	node_count: i32,
	pid_table:  [MAX_PIDS]i32, // logical PID -> index in `nodes`
	nodes:      [MAX_NODES]Node,
	stats:      BwStats,
}

fnv1a64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	res := h
	for s := u64(0); s < 64; s += 8 {
		res ~= (v >> s) & 0xFF
		res *= 1099511628211
	}
	return res
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}
