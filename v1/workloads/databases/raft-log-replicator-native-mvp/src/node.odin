package raft

RaftNode :: struct {
	id:              u8,
	role:            Role,
	current_term:    u32,
	voted_for:       i8, // -1 if none
	votes_mask:      u8,

	// Log compacted at (snapshot_index, snapshot_term).
	// Entry at global index idx (where idx > snapshot_index) lives at entries[idx - snapshot_index - 1].
	entries:         [MAX_LOG_ENTRIES]LogEntry,
	log_len:         u32,
	snapshot_index:  u32,
	snapshot_term:   u32,
	snapshot_state:  SnapshotState,
	has_snapshot:    bool,

	commit_index:    u32,
	last_applied:    u32,

	// Leader replication state
	next_index:      [NUM_NODES]u32,
	match_index:     [NUM_NODES]u32,

	// Timers & PRNG
	election_ticks:  u32,
	election_limit:  u32,
	heartbeat_ticks: u32,
	rng:             u64,

	fsm:             FsmState,
}

node_rng_next :: proc "contextless" (n: ^RaftNode) -> u64 {
	n.rng += 0x9e3779b97f4a7c15
	z := n.rng
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

node_reset_election_timer :: proc "contextless" (n: ^RaftNode) {
	n.election_ticks = 0
	// Randomized election timeout in [14..26] ticks
	n.election_limit = 14 + u32(node_rng_next(n) % 13)
}

node_init :: proc "contextless" (n: ^RaftNode, id: u8, seed: u64) {
	n.id = id
	n.role = .Follower
	n.current_term = 0
	n.voted_for = -1
	n.votes_mask = 0
	n.log_len = 0
	n.snapshot_index = 0
	n.snapshot_term = 0
	n.has_snapshot = false
	n.commit_index = 0
	n.last_applied = 0
	n.heartbeat_ticks = 0
	n.rng = seed ~ (u64(id + 1) * 0x517cc1b727220a95)
	for i := 0; i < NUM_NODES; i += 1 {
		n.next_index[i] = 1
		n.match_index[i] = 0
	}
	fsm_reset(&n.fsm)
	node_reset_election_timer(n)
}

node_last_log_index :: proc "contextless" (n: ^RaftNode) -> u32 {
	return n.snapshot_index + n.log_len
}

node_term_at :: proc "contextless" (n: ^RaftNode, idx: u32) -> (u32, bool) {
	if idx == 0 {
		return 0, true
	}
	if idx == n.snapshot_index {
		return n.snapshot_term, true
	}
	if idx < n.snapshot_index || idx > n.snapshot_index + n.log_len {
		return 0, false
	}
	return n.entries[idx - n.snapshot_index - 1].term, true
}

node_last_log_term :: proc "contextless" (n: ^RaftNode) -> u32 {
	if n.log_len == 0 {
		return n.snapshot_term
	}
	return n.entries[n.log_len - 1].term
}

node_become_follower :: proc "contextless" (n: ^RaftNode, term: u32) {
	if term > n.current_term {
		n.current_term = term
		n.voted_for = -1
	}
	n.role = .Follower
	n.votes_mask = 0
	node_reset_election_timer(n)
}

node_append_entry :: proc "contextless" (n: ^RaftNode, e: LogEntry) -> bool {
	if n.log_len >= MAX_LOG_ENTRIES {
		return false
	}
	n.entries[n.log_len] = e
	n.log_len += 1
	return true
}

node_apply_committed :: proc "contextless" (n: ^RaftNode) {
	for n.last_applied < n.commit_index {
		next_idx := n.last_applied + 1
		if next_idx <= n.snapshot_index {
			n.last_applied = n.snapshot_index
			continue
		}
		off := next_idx - n.snapshot_index - 1
		if off >= n.log_len {
			break
		}
		fsm_apply(&n.fsm, &n.entries[off])
		n.last_applied = next_idx
	}
}

node_maybe_compact :: proc "contextless" (n: ^RaftNode) {
	if n.last_applied <= n.snapshot_index + SNAPSHOT_THRESHOLD {
		return
	}
	compact_to := n.last_applied - 8
	if compact_to <= n.snapshot_index {
		return
	}
	term, ok := node_term_at(n, compact_to)
	if !ok {
		return
	}
	// Note: snapshot holds FSM state up to last_applied; advance compact_to = n.last_applied
	snap_idx := n.last_applied
	snap_term, ok2 := node_term_at(n, snap_idx)
	if !ok2 {
		return
	}
	n.snapshot_state = fsm_take_snapshot(&n.fsm, snap_idx, snap_term)
	n.has_snapshot = true

	drop := snap_idx - n.snapshot_index
	rem := n.log_len - drop
	for i := u32(0); i < rem; i += 1 {
		n.entries[i] = n.entries[drop + i]
	}
	n.log_len = rem
	n.snapshot_index = snap_idx
	n.snapshot_term = snap_term
}
