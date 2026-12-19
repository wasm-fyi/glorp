package raft

NUM_NODES :: 3
QUORUM :: 2
MAX_LOG_ENTRIES :: 512
MAX_BATCH_ENTRIES :: 8
MAX_NET_QUEUE :: 256
KV_SLOTS :: 128
SNAPSHOT_THRESHOLD :: 48

Role :: enum u8 {
	Follower,
	Candidate,
	Leader,
}

OpKind :: enum u8 {
	Noop,
	Set,
	Add,
	Cas,
	Del,
}

LogEntry :: struct {
	term:    u32,
	index:   u32,
	op:      OpKind,
	key:     u32,
	val:     i64,
	cas_exp: i64,
}

MsgType :: enum u8 {
	None,
	RequestVoteReq,
	RequestVoteResp,
	AppendEntriesReq,
	AppendEntriesResp,
	InstallSnapshotReq,
	InstallSnapshotResp,
}

SnapshotState :: struct {
	last_index: u32,
	last_term:  u32,
	kv_vals:    [KV_SLOTS]i64,
	kv_present: [KV_SLOTS]u8,
	applied_n:  u32,
}

RpcMessage :: struct {
	kind:           MsgType,
	from:           u8,
	to:             u8,
	deliver_tick:   u32,
	term:           u32,
	// RequestVote
	last_log_index: u32,
	last_log_term:  u32,
	vote_granted:   bool,
	// AppendEntries
	prev_log_index: u32,
	prev_log_term:  u32,
	leader_commit:  u32,
	entry_count:    u16,
	entries:        [MAX_BATCH_ENTRIES]LogEntry,
	// AppendEntriesResp + conflict backtracking
	success:        bool,
	match_index:    u32,
	conflict_term:  u32,
	conflict_index: u32,
	// Snapshot
	snap:           SnapshotState,
}

ClusterStats :: struct {
	elections_started:   u32,
	heartbeats_sent:     u32,
	append_rpcs:         u32,
	conflict_backtracks: u32,
	snapshots_installed: u32,
	commands_committed:  u32,
	entries_truncated:   u32,
}
