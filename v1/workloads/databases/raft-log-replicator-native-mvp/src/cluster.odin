package raft

RaftCluster :: struct {
	nodes:          [NUM_NODES]RaftNode,
	queue:          [MAX_NET_QUEUE]RpcMessage,
	q_head:         u32,
	q_tail:         u32,
	q_count:        u32,
	tick:           u32,
	isolated_mask:  u8, // bit i set => node i cannot send or receive
	drop_modulo:    u32,
	stats:          ClusterStats,
	rng:            u64,
	// Safety tracking: term -> leader id (-1 if none), committed op hash by log index
	term_leader:    [256]i8,
	committed_term: [1024]u32,
	committed_key:  [1024]u32,
	safety_error:   u32,
}

cluster_rng :: proc "contextless" (c: ^RaftCluster) -> u64 {
	c.rng += 0x9e3779b97f4a7c15
	z := c.rng
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

cluster_init :: proc "contextless" (c: ^RaftCluster, seed: u64) {
	c.q_head = 0
	c.q_tail = 0
	c.q_count = 0
	c.tick = 0
	c.isolated_mask = 0
	c.drop_modulo = 0
	c.stats = ClusterStats{}
	c.rng = seed
	c.safety_error = 0
	for i := 0; i < 256; i += 1 {
		c.term_leader[i] = -1
	}
	for i := 0; i < 1024; i += 1 {
		c.committed_term[i] = 0
		c.committed_key[i] = 0
	}
	for i := 0; i < NUM_NODES; i += 1 {
		node_init(&c.nodes[i], u8(i), seed ~ (u64(i + 1) * 0x9e3779b97f4a7c15))
	}
}

cluster_send :: proc "contextless" (c: ^RaftCluster, msg: RpcMessage) {
	bit_from := u8(1) << msg.from
	bit_to := u8(1) << msg.to
	if (c.isolated_mask & (bit_from | bit_to)) != 0 {
		return
	}
	if c.drop_modulo > 0 && (cluster_rng(c) % u64(c.drop_modulo)) == 0 {
		return
	}
	if c.q_count >= MAX_NET_QUEUE {
		return
	}
	m := msg
	delay := u32(1 + (cluster_rng(c) % 3))
	m.deliver_tick = c.tick + delay
	c.queue[c.q_tail] = m
	c.q_tail = (c.q_tail + 1) % MAX_NET_QUEUE
	c.q_count += 1
}

cluster_become_leader :: proc "contextless" (c: ^RaftCluster, n: ^RaftNode) {
	n.role = .Leader
	n.heartbeat_ticks = 0
	if n.current_term < 256 {
		prev := c.term_leader[n.current_term]
		if prev != -1 && prev != i8(n.id) {
			c.safety_error = 0xDEAD1001 // Two leaders in same term!
		}
		c.term_leader[n.current_term] = i8(n.id)
	}
	last_idx := node_last_log_index(n)
	for i := 0; i < NUM_NODES; i += 1 {
		n.next_index[i] = last_idx + 1
		n.match_index[i] = 0
	}
	n.match_index[n.id] = last_idx

	// Append leader no-op barrier entry in current term (Raft §5.4.2)
	noop := LogEntry{
		term  = n.current_term,
		index = last_idx + 1,
		op    = .Noop,
		key   = 0,
		val   = 0,
	}
	if node_append_entry(n, noop) {
		n.match_index[n.id] = noop.index
		n.next_index[n.id] = noop.index + 1
	}
	cluster_send_append_all(c, n)
}

cluster_send_append_to :: proc "contextless" (c: ^RaftCluster, n: ^RaftNode, peer: u8) {
	ni := n.next_index[peer]
	if ni <= n.snapshot_index && n.has_snapshot {
		msg: RpcMessage
		msg.kind = .InstallSnapshotReq
		msg.from = n.id
		msg.to = peer
		msg.term = n.current_term
		msg.snap = n.snapshot_state
		cluster_send(c, msg)
		return
	}

	prev_idx := ni - 1 if ni > 0 else 0
	prev_term, ok := node_term_at(n, prev_idx)
	if !ok {
		prev_idx = n.snapshot_index
		prev_term = n.snapshot_term
		ni = prev_idx + 1
	}

	msg: RpcMessage
	msg.kind = .AppendEntriesReq
	msg.from = n.id
	msg.to = peer
	msg.term = n.current_term
	msg.prev_log_index = prev_idx
	msg.prev_log_term = prev_term
	msg.leader_commit = n.commit_index

	last_idx := node_last_log_index(n)
	cnt := u16(0)
	for idx := ni; idx <= last_idx && cnt < MAX_BATCH_ENTRIES; idx += 1 {
		off := idx - n.snapshot_index - 1
		msg.entries[cnt] = n.entries[off]
		cnt += 1
	}
	msg.entry_count = cnt
	c.stats.append_rpcs += 1
	if cnt == 0 {
		c.stats.heartbeats_sent += 1
	}
	cluster_send(c, msg)
}

cluster_send_append_all :: proc "contextless" (c: ^RaftCluster, n: ^RaftNode) {
	for p := u8(0); p < NUM_NODES; p += 1 {
		if p != n.id {
			cluster_send_append_to(c, n, p)
		}
	}
}

cluster_start_election :: proc "contextless" (c: ^RaftCluster, n: ^RaftNode) {
	n.current_term += 1
	n.role = .Candidate
	n.voted_for = i8(n.id)
	n.votes_mask = u8(1) << n.id
	node_reset_election_timer(n)
	c.stats.elections_started += 1

	last_idx := node_last_log_index(n)
	last_term := node_last_log_term(n)
	for p := u8(0); p < NUM_NODES; p += 1 {
		if p != n.id {
			msg: RpcMessage
			msg.kind = .RequestVoteReq
			msg.from = n.id
			msg.to = p
			msg.term = n.current_term
			msg.last_log_index = last_idx
			msg.last_log_term = last_term
			cluster_send(c, msg)
		}
	}
}

cluster_advance_commit :: proc "contextless" (c: ^RaftCluster, n: ^RaftNode) {
	if n.role != .Leader {
		return
	}
	last_idx := node_last_log_index(n)
	for idx := last_idx; idx > n.commit_index; idx -= 1 {
		t, ok := node_term_at(n, idx)
		if !ok || t != n.current_term {
			continue
		}
		replicas := 0
		for p := 0; p < NUM_NODES; p += 1 {
			if n.match_index[p] >= idx {
				replicas += 1
			}
		}
		if replicas >= QUORUM {
			n.commit_index = idx
			c.stats.commands_committed += 1
			break
		}
	}
	node_apply_committed(n)
	node_maybe_compact(n)
}

cluster_handle_rpc :: proc "contextless" (c: ^RaftCluster, msg: ^RpcMessage) {
	n := &c.nodes[msg.to]

	if msg.term > n.current_term {
		node_become_follower(n, msg.term)
	}

	switch msg.kind {
	case .None:
		return

	case .RequestVoteReq:
		resp: RpcMessage
		resp.kind = .RequestVoteResp
		resp.from = n.id
		resp.to = msg.from
		resp.term = n.current_term
		resp.vote_granted = false

		if msg.term == n.current_term {
			my_last_term := node_last_log_term(n)
			my_last_idx := node_last_log_index(n)
			up_to_date := (msg.last_log_term > my_last_term) ||
				(msg.last_log_term == my_last_term && msg.last_log_index >= my_last_idx)
			can_vote := (n.voted_for == -1 || n.voted_for == i8(msg.from))
			if can_vote && up_to_date {
				n.voted_for = i8(msg.from)
				node_reset_election_timer(n)
				resp.vote_granted = true
			}
		}
		cluster_send(c, resp)

	case .RequestVoteResp:
		if n.role != .Candidate || msg.term != n.current_term {
			return
		}
		if msg.vote_granted {
			n.votes_mask |= (u8(1) << msg.from)
			count := 0
			for p := u8(0); p < NUM_NODES; p += 1 {
				if (n.votes_mask & (u8(1) << p)) != 0 {
					count += 1
				}
			}
			if count >= QUORUM {
				cluster_become_leader(c, n)
			}
		}

	case .AppendEntriesReq:
		resp: RpcMessage
		resp.kind = .AppendEntriesResp
		resp.from = n.id
		resp.to = msg.from
		resp.term = n.current_term
		resp.success = false
		resp.match_index = 0
		resp.conflict_term = 0
		resp.conflict_index = 0

		if msg.term < n.current_term {
			cluster_send(c, resp)
			return
		}

		if n.role != .Follower {
			node_become_follower(n, msg.term)
		} else {
			node_reset_election_timer(n)
		}

		last_idx := node_last_log_index(n)
		if msg.prev_log_index > last_idx {
			resp.conflict_index = last_idx + 1
			resp.conflict_term = 0
			cluster_send(c, resp)
			return
		}

		if msg.prev_log_index < n.snapshot_index {
			// Leader is sending entries behind our snapshot; skip overlapping prefix
			overlap := n.snapshot_index - msg.prev_log_index
			if u32(msg.entry_count) <= overlap {
				resp.success = true
				resp.match_index = n.snapshot_index
				if msg.leader_commit > n.commit_index {
					n.commit_index = min(msg.leader_commit, node_last_log_index(n))
					node_apply_committed(n)
				}
				cluster_send(c, resp)
				return
			}
		} else {
			pt, ok := node_term_at(n, msg.prev_log_index)
			if !ok || pt != msg.prev_log_term {
				resp.conflict_term = pt
				// Scan backwards to first index with conflict_term
				ci := msg.prev_log_index
				for ci > n.snapshot_index + 1 {
					t_prev, ok_prev := node_term_at(n, ci - 1)
					if !ok_prev || t_prev != pt {
						break
					}
					ci -= 1
				}
				resp.conflict_index = ci
				cluster_send(c, resp)
				return
			}
		}

		// Reconcile incoming entries against local log (truncating only on conflict)
		for k := u16(0); k < msg.entry_count; k += 1 {
			e := msg.entries[k]
			if e.index <= n.snapshot_index {
				continue
			}
			local_last := node_last_log_index(n)
			if e.index <= local_last {
				lt, _ := node_term_at(n, e.index)
				if lt != e.term {
					new_len := e.index - n.snapshot_index - 1
					if new_len < n.log_len {
						c.stats.entries_truncated += (n.log_len - new_len)
						n.log_len = new_len
					}
					_ = node_append_entry(n, e)
				}
			} else {
				_ = node_append_entry(n, e)
			}
		}

		if msg.leader_commit > n.commit_index {
			n.commit_index = min(msg.leader_commit, node_last_log_index(n))
			node_apply_committed(n)
			node_maybe_compact(n)
		}

		// Record committed log index safety check
		for ci := n.snapshot_index + 1; ci <= n.commit_index && ci < 1024; ci += 1 {
			et, ok_e := node_term_at(n, ci)
			if ok_e {
				ek := n.entries[ci - n.snapshot_index - 1].key
				if c.committed_term[ci] == 0 {
					c.committed_term[ci] = et
					c.committed_key[ci] = ek
				} else if c.committed_term[ci] != et || c.committed_key[ci] != ek {
					c.safety_error = 0xDEAD2002 // Log Matching / State Machine safety violation!
				}
			}
		}

		resp.success = true
		resp.match_index = msg.prev_log_index + u32(msg.entry_count)
		cluster_send(c, resp)

	case .AppendEntriesResp:
		if n.role != .Leader || msg.term != n.current_term {
			return
		}
		p := msg.from
		if msg.success {
			if msg.match_index > n.match_index[p] {
				n.match_index[p] = msg.match_index
			}
			n.next_index[p] = n.match_index[p] + 1
			cluster_advance_commit(c, n)
		} else {
			// Fast conflict-term backtracking
			c.stats.conflict_backtracks += 1
			if msg.conflict_term != 0 {
				// Find last index in leader's log with conflict_term
				found_idx := u32(0)
				last_idx := node_last_log_index(n)
				for idx := last_idx; idx > n.snapshot_index; idx -= 1 {
					lt, ok_t := node_term_at(n, idx)
					if ok_t && lt == msg.conflict_term {
						found_idx = idx
						break
					}
				}
				if found_idx > 0 {
					n.next_index[p] = found_idx + 1
				} else {
					n.next_index[p] = max(u32(1), msg.conflict_index)
				}
			} else {
				n.next_index[p] = max(u32(1), msg.conflict_index)
			}
			cluster_send_append_to(c, n, p)
		}

	case .InstallSnapshotReq:
		resp: RpcMessage
		resp.kind = .InstallSnapshotResp
		resp.from = n.id
		resp.to = msg.from
		resp.term = n.current_term
		resp.match_index = n.snapshot_index

		if msg.term < n.current_term {
			cluster_send(c, resp)
			return
		}
		if n.role != .Follower {
			node_become_follower(n, msg.term)
		} else {
			node_reset_election_timer(n)
		}
		if msg.snap.last_index > n.snapshot_index {
			s := msg.snap
			fsm_install_snapshot(&n.fsm, &s)
			n.snapshot_state = s
			n.has_snapshot = true
			if msg.snap.last_index >= node_last_log_index(n) {
				n.log_len = 0
			} else {
				drop := msg.snap.last_index - n.snapshot_index
				rem := n.log_len - drop
				for i := u32(0); i < rem; i += 1 {
					n.entries[i] = n.entries[drop + i]
				}
				n.log_len = rem
			}
			n.snapshot_index = msg.snap.last_index
			n.snapshot_term = msg.snap.last_term
			if n.commit_index < n.snapshot_index {
				n.commit_index = n.snapshot_index
			}
			if n.last_applied < n.snapshot_index {
				n.last_applied = n.snapshot_index
			}
			c.stats.snapshots_installed += 1
		}
		resp.match_index = n.snapshot_index
		cluster_send(c, resp)

	case .InstallSnapshotResp:
		if n.role != .Leader || msg.term != n.current_term {
			return
		}
		p := msg.from
		if msg.match_index > n.match_index[p] {
			n.match_index[p] = msg.match_index
		}
		n.next_index[p] = max(n.next_index[p], msg.match_index + 1)
		cluster_advance_commit(c, n)
	}
}

cluster_find_leader :: proc "contextless" (c: ^RaftCluster) -> i8 {
	best_id := i8(-1)
	best_term := u32(0)
	for i := 0; i < NUM_NODES; i += 1 {
		n := &c.nodes[i]
		if n.role == .Leader && n.current_term >= best_term {
			best_term = n.current_term
			best_id = i8(i)
		}
	}
	return best_id
}

cluster_submit_command :: proc "contextless" (c: ^RaftCluster, op: OpKind, key: u32, val: i64, cas_exp: i64) -> bool {
	lid := cluster_find_leader(c)
	if lid < 0 {
		return false
	}
	n := &c.nodes[lid]
	idx := node_last_log_index(n) + 1
	e := LogEntry{
		term    = n.current_term,
		index   = idx,
		op      = op,
		key     = key,
		val     = val,
		cas_exp = cas_exp,
	}
	if !node_append_entry(n, e) {
		return false
	}
	n.match_index[n.id] = idx
	n.next_index[n.id] = idx + 1
	return true
}

cluster_step :: proc "contextless" (c: ^RaftCluster) {
	c.tick += 1

	// Deliver ready RPC messages in FIFO scan
	rem_count := c.q_count
	for i := u32(0); i < rem_count; i += 1 {
		m := c.queue[c.q_head]
		c.q_head = (c.q_head + 1) % MAX_NET_QUEUE
		c.q_count -= 1

		if m.deliver_tick <= c.tick {
			bit_from := u8(1) << m.from
			bit_to := u8(1) << m.to
			if (c.isolated_mask & (bit_from | bit_to)) == 0 {
				cluster_handle_rpc(c, &m)
			}
		} else {
			c.queue[c.q_tail] = m
			c.q_tail = (c.q_tail + 1) % MAX_NET_QUEUE
			c.q_count += 1
		}
	}

	// Tick node timers
	for i := 0; i < NUM_NODES; i += 1 {
		n := &c.nodes[i]
		if n.role == .Leader {
			n.heartbeat_ticks += 1
			if n.heartbeat_ticks >= 4 {
				n.heartbeat_ticks = 0
				cluster_send_append_all(c, n)
			}
		} else {
			n.election_ticks += 1
			if n.election_ticks >= n.election_limit {
				cluster_start_election(c, n)
			}
		}
	}
}
