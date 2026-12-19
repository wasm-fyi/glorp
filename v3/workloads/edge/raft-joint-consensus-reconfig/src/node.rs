use crate::config::Configuration;
use crate::rpc::{LogEntry, LogPayload, RpcMessage};
use crate::state_machine::{EdgeStateMachine, KvCommand};
use crate::storage_ffi;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Role {
    Follower,
    PreCandidate,
    Candidate,
    Leader,
}

pub struct RaftNode {
    pub id: u8,
    pub role: Role,
    pub current_term: u64,
    pub voted_for: Option<u8>,
    pub config: Configuration,
    // Log metadata mirrored into Memory 1 ($log_mem) WAL via postcard serialization
    pub snapshot_index: u64,
    pub snapshot_term: u64,
    pub snapshot_chunks: u32,
    pub log_terms: Vec<u64>, // indexed by (log_index - snapshot_index - 1)
    pub log_cache: Vec<LogEntry>,
    pub commit_index: u64,
    pub sm: EdgeStateMachine,
    // Election & PreVote timers
    pub election_timeout: u64,
    pub last_leader_contact: u64,
    pub last_tick: u64,
    pub prevotes_mask: u16,
    pub votes_mask: u16,
    // Leader replication & joint-consensus tracking
    pub next_index: [u64; 8],
    pub match_index: [u64; 8],
    pub inflight_snap_chunk: [u32; 8],
    pub pending_joint_index: Option<u64>,
    pub pending_final_index: Option<u64>,
    // Telemetry counters
    pub prevotes_rejected_lease: u64,
    pub elections_won: u64,
    pub snapshots_taken: u64,
    pub snapshots_installed: u64,
    pub joint_transitions: u64,
    pub leader_stepdowns: u64,
}

impl RaftNode {
    pub fn new(id: u8, initial_cfg: Configuration, election_timeout: u64) -> Self {
        Self {
            id,
            role: Role::Follower,
            current_term: 0,
            voted_for: None,
            config: initial_cfg,
            snapshot_index: 0,
            snapshot_term: 0,
            snapshot_chunks: 0,
            log_terms: Vec::new(),
            log_cache: Vec::new(),
            commit_index: 0,
            sm: EdgeStateMachine::new(),
            election_timeout,
            last_leader_contact: 0,
            last_tick: 0,
            prevotes_mask: 0,
            votes_mask: 0,
            next_index: [1; 8],
            match_index: [0; 8],
            inflight_snap_chunk: [0; 8],
            pending_joint_index: None,
            pending_final_index: None,
            prevotes_rejected_lease: 0,
            elections_won: 0,
            snapshots_taken: 0,
            snapshots_installed: 0,
            joint_transitions: 0,
            leader_stepdowns: 0,
        }
    }

    pub fn last_log_index(&self) -> u64 {
        self.snapshot_index + (self.log_terms.len() as u64)
    }

    pub fn last_log_term(&self) -> u64 {
        self.log_terms.last().copied().unwrap_or(self.snapshot_term)
    }

    pub fn term_at(&self, index: u64) -> Option<u64> {
        if index == 0 {
            return Some(0);
        }
        if index == self.snapshot_index {
            return Some(self.snapshot_term);
        }
        if index < self.snapshot_index {
            return None;
        }
        let rel = (index - self.snapshot_index - 1) as usize;
        self.log_terms.get(rel).copied()
    }

    fn set_term(&mut self, new_term: u64) {
        if new_term > self.current_term {
            let rc = storage_ffi::guard_term(self.id, new_term);
            assert_eq!(rc, 0);
            self.current_term = new_term;
            self.voted_for = None;
            if self.role == Role::Leader {
                self.leader_stepdowns += 1;
            }
            self.role = Role::Follower;
            self.pending_joint_index = None;
            self.pending_final_index = None;
        }
    }

    fn persist_entry(&mut self, entry: LogEntry) {
        let encoded = postcard::to_allocvec(&entry).expect("entry encode");
        let rc = storage_ffi::wal_append(self.id, entry.index, entry.term, &encoded);
        assert_eq!(rc, 0);
        // Apply configuration changes immediately upon append (standard Raft rule!)
        match &entry.payload {
            LogPayload::ConfigJoint(cfg) => {
                self.config = cfg.clone();
                if self.role == Role::Leader {
                    self.pending_joint_index = Some(entry.index);
                    self.init_peer_indices_for_config();
                }
            }
            LogPayload::ConfigFinal(cfg) => {
                self.config = cfg.clone();
                if self.role == Role::Leader {
                    self.pending_final_index = Some(entry.index);
                    self.init_peer_indices_for_config();
                }
            }
            _ => {}
        }
        self.log_terms.push(entry.term);
        self.log_cache.push(entry);
    }

    fn rebuild_wal_from_cache(&self) {
        storage_ffi::wal_clear_node(self.id, self.snapshot_index);
        for entry in &self.log_cache {
            let encoded = postcard::to_allocvec(entry).expect("entry re-encode");
            let rc = storage_ffi::wal_append(self.id, entry.index, entry.term, &encoded);
            assert_eq!(rc, 0);
        }
    }

    fn read_entry_from_wal(&self, index: u64) -> Option<LogEntry> {
        let mut buf = [0u8; 512];
        let len = storage_ffi::wal_read_verified(self.id, index, &mut buf)?;
        postcard::from_bytes::<LogEntry>(&buf[..len]).ok()
    }

    fn init_peer_indices_for_config(&mut self) {
        let next = self.last_log_index() + 1;
        for peer in self.config.all_members() {
            let p = peer as usize;
            if peer == self.id {
                self.match_index[p] = self.last_log_index();
                self.next_index[p] = next;
            } else if self.next_index[p] == 0 {
                self.next_index[p] = next;
            }
        }
    }

    fn is_log_up_to_date(&self, cand_last_term: u64, cand_last_idx: u64) -> bool {
        let my_term = self.last_log_term();
        let my_idx = self.last_log_index();
        cand_last_term > my_term || (cand_last_term == my_term && cand_last_idx >= my_idx)
    }

    /// Start PreVote phase (does NOT increment current_term — protects cluster from partitioned nodes!)
    pub fn start_prevote(&mut self, tick: u64, out: &mut Vec<RpcMessage>) {
        if !self.config.is_voter(self.id) || self.role == Role::Leader {
            return;
        }
        self.role = Role::PreCandidate;
        self.last_tick = tick;
        self.prevotes_mask = 1u16 << self.id;

        if self.config.has_quorum(self.prevotes_mask) {
            self.start_election(tick, out);
            return;
        }

        let next_term = self.current_term + 1;
        let last_idx = self.last_log_index();
        let last_term = self.last_log_term();
        for peer in self.config.all_members() {
            if peer == self.id || !self.config.is_voter(peer) {
                continue;
            }
            out.push(RpcMessage::PreVoteReq {
                from: self.id,
                to: peer,
                next_term,
                last_log_index: last_idx,
                last_log_term: last_term,
            });
        }
    }

    fn start_election(&mut self, tick: u64, out: &mut Vec<RpcMessage>) {
        let new_term = self.current_term + 1;
        let rc = storage_ffi::guard_term(self.id, new_term);
        assert_eq!(rc, 0);
        self.current_term = new_term;
        self.role = Role::Candidate;
        self.voted_for = Some(self.id);
        self.votes_mask = 1u16 << self.id;
        self.last_tick = tick;

        if self.config.has_quorum(self.votes_mask) {
            self.become_leader(tick, out);
            return;
        }

        let last_idx = self.last_log_index();
        let last_term = self.last_log_term();
        for peer in self.config.all_members() {
            if peer == self.id || !self.config.is_voter(peer) {
                continue;
            }
            out.push(RpcMessage::RequestVoteReq {
                from: self.id,
                to: peer,
                term: self.current_term,
                last_log_index: last_idx,
                last_log_term: last_term,
            });
        }
    }

    fn become_leader(&mut self, tick: u64, out: &mut Vec<RpcMessage>) {
        self.role = Role::Leader;
        self.elections_won += 1;
        self.last_leader_contact = tick;
        let next = self.last_log_index() + 1;
        self.next_index = [next; 8];
        self.match_index = [0; 8];
        self.inflight_snap_chunk = [0; 8];
        self.match_index[self.id as usize] = self.last_log_index();

        // Append Raft leader no-op entry to commit entries from previous terms safely
        let noop = LogEntry {
            term: self.current_term,
            index: self.last_log_index() + 1,
            payload: LogPayload::Noop,
        };
        self.persist_entry(noop);
        self.match_index[self.id as usize] = self.last_log_index();

        // If we became leader mid-joint-consensus (C_old,new), track it so we finalize once committed
        if self.config.is_joint() {
            self.pending_joint_index = Some(self.last_log_index());
        }

        self.broadcast_append_entries(out);
    }

    pub fn propose_command(&mut self, cmd: KvCommand, out: &mut Vec<RpcMessage>) -> bool {
        if self.role != Role::Leader {
            return false;
        }
        let entry = LogEntry {
            term: self.current_term,
            index: self.last_log_index() + 1,
            payload: LogPayload::Command(cmd),
        };
        self.persist_entry(entry);
        self.match_index[self.id as usize] = self.last_log_index();
        self.advance_leader_commit(out);
        self.broadcast_append_entries(out);
        true
    }

    /// Initiate Phase 1 of Ongaro Joint Consensus: C_old -> C_old,new
    pub fn propose_joint_reconfig(&mut self, new_voters: &[u8], out: &mut Vec<RpcMessage>) -> bool {
        if self.role != Role::Leader || self.config.is_joint() {
            return false;
        }
        let Some(joint_cfg) = self.config.begin_joint(new_voters) else {
            return false;
        };
        let entry = LogEntry {
            term: self.current_term,
            index: self.last_log_index() + 1,
            payload: LogPayload::ConfigJoint(joint_cfg),
        };
        self.joint_transitions += 1;
        self.persist_entry(entry);
        self.match_index[self.id as usize] = self.last_log_index();
        self.broadcast_append_entries(out);
        true
    }

    pub fn broadcast_append_entries(&mut self, out: &mut Vec<RpcMessage>) {
        if self.role != Role::Leader {
            return;
        }
        let peers = self.config.all_members();
        for peer in peers {
            if peer == self.id {
                continue;
            }
            self.send_replication_to(peer, out);
        }
    }

    fn send_replication_to(&mut self, peer: u8, out: &mut Vec<RpcMessage>) {
        let p = peer as usize;
        let next = self.next_index[p].max(1);

        // If follower lags behind compacted snapshot_index, stream chunk from Memory 2 ($snap_mem)!
        if self.snapshot_index > 0 && next <= self.snapshot_index {
            let chunk_idx = self.inflight_snap_chunk[p];
            if chunk_idx < self.snapshot_chunks {
                let mut buf = [0u8; 256];
                if let Some((len, _crc)) =
                    storage_ffi::snap_read_chunk_verified(self.id, chunk_idx, &mut buf)
                {
                    out.push(RpcMessage::InstallSnapshotReq {
                        from: self.id,
                        to: peer,
                        term: self.current_term,
                        last_included_index: self.snapshot_index,
                        last_included_term: self.snapshot_term,
                        chunk_idx,
                        total_chunks: self.snapshot_chunks,
                        data: buf[..len].to_vec(),
                    });
                    return;
                }
            }
        }

        let prev_idx = next - 1;
        let prev_term = self.term_at(prev_idx).unwrap_or(self.snapshot_term);
        let last_idx = self.last_log_index();
        let mut entries = Vec::new();
        let max_batch = 8u64;
        let end = last_idx.min(next + max_batch - 1);
        for idx in next..=end {
            // Read and CRC-verify directly from Memory 1 ($log_mem) via tail-recursive binary search!
            if let Some(ent) = self.read_entry_from_wal(idx) {
                entries.push(ent);
            }
        }

        out.push(RpcMessage::AppendEntriesReq {
            from: self.id,
            to: peer,
            term: self.current_term,
            prev_log_index: prev_idx,
            prev_log_term: prev_term,
            entries,
            leader_commit: self.commit_index,
        });
    }

    pub fn take_snapshot(&mut self) {
        if self.sm.last_applied <= self.snapshot_index {
            return;
        }
        let snap_idx = self.sm.last_applied;
        let Some(snap_term) = self.term_at(snap_idx) else {
            return;
        };
        let (chunks, _bytes) =
            self.sm
                .write_snapshot_to_arena(self.id, snap_idx, snap_term, &self.config);
        // Compact log entries <= snap_idx and rewrite compacted tail in Memory 1 ($log_mem)
        let drop_cnt = (snap_idx - self.snapshot_index) as usize;
        if drop_cnt <= self.log_terms.len() {
            self.log_terms.drain(0..drop_cnt);
            self.log_cache.drain(0..drop_cnt);
        }
        self.snapshot_index = snap_idx;
        self.snapshot_term = snap_term;
        self.snapshot_chunks = chunks;
        self.snapshots_taken += 1;
        self.rebuild_wal_from_cache();
    }

    fn apply_committed(&mut self) {
        while self.sm.last_applied < self.commit_index {
            let next_apply = self.sm.last_applied + 1;
            if next_apply <= self.snapshot_index {
                self.sm.last_applied = self.snapshot_index;
                continue;
            }
            if let Some(entry) = self.read_entry_from_wal(next_apply) {
                match &entry.payload {
                    LogPayload::Command(cmd) => self.sm.apply(next_apply, cmd),
                    LogPayload::Noop | LogPayload::ConfigJoint(_) | LogPayload::ConfigFinal(_) => {
                        self.sm.last_applied = next_apply;
                    }
                }
            } else {
                break;
            }
        }
    }

    fn advance_leader_commit(&mut self, out: &mut Vec<RpcMessage>) {
        if self.role != Role::Leader {
            return;
        }
        let candidate_commit = self.config.joint_commit_index(&self.match_index);
        if candidate_commit > self.commit_index
            && self.term_at(candidate_commit) == Some(self.current_term)
        {
            self.commit_index = candidate_commit;
            self.apply_committed();

            // Phase 2 of Joint Consensus: once C_old,new is committed, automatically append C_new!
            if let Some(j_idx) = self.pending_joint_index {
                if self.commit_index >= j_idx && self.config.is_joint() {
                    self.pending_joint_index = None;
                    if let Some(final_cfg) = self.config.finalize_joint() {
                        let entry = LogEntry {
                            term: self.current_term,
                            index: self.last_log_index() + 1,
                            payload: LogPayload::ConfigFinal(final_cfg),
                        };
                        self.joint_transitions += 1;
                        self.persist_entry(entry);
                        self.match_index[self.id as usize] = self.last_log_index();
                        self.broadcast_append_entries(out);
                    }
                }
            }

            // Once C_new is committed, propagate commit index; if this leader was removed from C_new, step down cleanly!
            if let Some(f_idx) = self.pending_final_index {
                if self.commit_index >= f_idx {
                    self.pending_final_index = None;
                    self.broadcast_append_entries(out);
                    if !self.config.is_voter(self.id) {
                        self.role = Role::Follower;
                        self.leader_stepdowns += 1;
                    }
                }
            }
        }
    }

    pub fn handle_message(&mut self, msg: RpcMessage, tick: u64, out: &mut Vec<RpcMessage>) {
        self.last_tick = tick;
        match msg {
            RpcMessage::PreVoteReq {
                from,
                next_term,
                last_log_index,
                last_log_term,
                ..
            } => {
                // PreVote disruption guard (§9.6): active leader or follower with valid leader lease rejects PreVote!
                let leader_lease_valid = self.role == Role::Leader
                    || (self.last_leader_contact > 0
                        && tick < self.last_leader_contact + self.election_timeout);
                let granted = if leader_lease_valid {
                    self.prevotes_rejected_lease += 1;
                    false
                } else {
                    next_term > self.current_term
                        && self.is_log_up_to_date(last_log_term, last_log_index)
                };
                out.push(RpcMessage::PreVoteResp {
                    from: self.id,
                    to: from,
                    term: self.current_term,
                    granted,
                });
            }
            RpcMessage::PreVoteResp {
                from,
                term,
                granted,
                ..
            } => {
                if term > self.current_term {
                    self.set_term(term);
                    return;
                }
                if self.role == Role::PreCandidate && granted {
                    self.prevotes_mask |= 1u16 << from;
                    if self.config.has_quorum(self.prevotes_mask) {
                        self.start_election(tick, out);
                    }
                }
            }
            RpcMessage::RequestVoteReq {
                from,
                term,
                last_log_index,
                last_log_term,
                ..
            } => {
                if term > self.current_term {
                    self.set_term(term);
                }
                let can_vote = self.voted_for.is_none() || self.voted_for == Some(from);
                let granted = term == self.current_term
                    && can_vote
                    && self.is_log_up_to_date(last_log_term, last_log_index);
                if granted {
                    self.voted_for = Some(from);
                    self.last_leader_contact = tick;
                }
                out.push(RpcMessage::RequestVoteResp {
                    from: self.id,
                    to: from,
                    term: self.current_term,
                    granted,
                });
            }
            RpcMessage::RequestVoteResp {
                from,
                term,
                granted,
                ..
            } => {
                if term > self.current_term {
                    self.set_term(term);
                    return;
                }
                if self.role == Role::Candidate && term == self.current_term && granted {
                    self.votes_mask |= 1u16 << from;
                    if self.config.has_quorum(self.votes_mask) {
                        self.become_leader(tick, out);
                    }
                }
            }
            RpcMessage::AppendEntriesReq {
                from,
                term,
                prev_log_index,
                prev_log_term,
                entries,
                leader_commit,
                ..
            } => {
                if term < self.current_term {
                    out.push(RpcMessage::AppendEntriesResp {
                        from: self.id,
                        to: from,
                        term: self.current_term,
                        success: false,
                        match_index: 0,
                        conflict_index: self.last_log_index() + 1,
                    });
                    return;
                }
                if term > self.current_term {
                    self.set_term(term);
                } else {
                    self.role = Role::Follower;
                }
                self.last_leader_contact = tick;

                // Check prev_log_index / prev_log_term consistency
                if prev_log_index > self.last_log_index() {
                    out.push(RpcMessage::AppendEntriesResp {
                        from: self.id,
                        to: from,
                        term: self.current_term,
                        success: false,
                        match_index: 0,
                        conflict_index: self.last_log_index() + 1,
                    });
                    return;
                }
                if prev_log_index >= self.snapshot_index {
                    if self.term_at(prev_log_index) != Some(prev_log_term) {
                        let conflict = prev_log_index.saturating_sub(1).max(self.snapshot_index + 1);
                        out.push(RpcMessage::AppendEntriesResp {
                            from: self.id,
                            to: from,
                            term: self.current_term,
                            success: false,
                            match_index: 0,
                            conflict_index: conflict,
                        });
                        return;
                    }
                }

                // Append new entries (truncating conflicting suffix if any)
                let mut truncated = false;
                for ent in entries {
                    if ent.index <= self.snapshot_index {
                        continue;
                    }
                    if let Some(existing_term) = self.term_at(ent.index) {
                        if existing_term != ent.term {
                            let keep = (ent.index - self.snapshot_index - 1) as usize;
                            self.log_terms.truncate(keep);
                            self.log_cache.truncate(keep);
                            truncated = true;
                            self.rebuild_wal_from_cache();
                            self.persist_entry(ent);
                        }
                    } else {
                        self.persist_entry(ent);
                    }
                }
                let _ = truncated;

                if leader_commit > self.commit_index {
                    self.commit_index = leader_commit.min(self.last_log_index());
                    self.apply_committed();
                }

                out.push(RpcMessage::AppendEntriesResp {
                    from: self.id,
                    to: from,
                    term: self.current_term,
                    success: true,
                    match_index: self.last_log_index(),
                    conflict_index: 0,
                });
            }
            RpcMessage::AppendEntriesResp {
                from,
                term,
                success,
                match_index,
                conflict_index,
                ..
            } => {
                if term > self.current_term {
                    self.set_term(term);
                    return;
                }
                if self.role != Role::Leader || term != self.current_term {
                    return;
                }
                let p = from as usize;
                if success {
                    if match_index > self.match_index[p] {
                        self.match_index[p] = match_index;
                    }
                    self.next_index[p] = self.match_index[p] + 1;
                    self.advance_leader_commit(out);
                    if self.next_index[p] <= self.last_log_index() {
                        self.send_replication_to(from, out);
                    }
                } else {
                    self.next_index[p] = conflict_index.max(1);
                    self.inflight_snap_chunk[p] = 0;
                    self.send_replication_to(from, out);
                }
            }
            RpcMessage::InstallSnapshotReq {
                from,
                term,
                last_included_index,
                last_included_term,
                chunk_idx,
                total_chunks,
                data,
                ..
            } => {
                if term < self.current_term {
                    out.push(RpcMessage::InstallSnapshotResp {
                        from: self.id,
                        to: from,
                        term: self.current_term,
                        chunk_idx,
                        done: false,
                        last_included_index: self.snapshot_index,
                    });
                    return;
                }
                if term > self.current_term {
                    self.set_term(term);
                } else {
                    self.role = Role::Follower;
                }
                self.last_leader_contact = tick;

                if last_included_index <= self.snapshot_index {
                    out.push(RpcMessage::InstallSnapshotResp {
                        from: self.id,
                        to: from,
                        term: self.current_term,
                        chunk_idx,
                        done: true,
                        last_included_index: self.snapshot_index,
                    });
                    return;
                }

                let rc = storage_ffi::snap_write_chunk(self.id, chunk_idx, &data);
                assert_eq!(rc, 0);
                let done = chunk_idx + 1 >= total_chunks;
                if done {
                    storage_ffi::snap_set_meta(
                        self.id,
                        last_included_index,
                        last_included_term,
                        total_chunks,
                        0,
                    );
                    let img = self.sm.install_snapshot_from_arena(self.id, total_chunks);
                    self.snapshot_index = img.last_index;
                    self.snapshot_term = img.last_term;
                    self.snapshot_chunks = total_chunks;
                    self.config = img.config;
                    self.commit_index = self.commit_index.max(img.last_index);
                    self.log_terms.clear();
                    self.log_cache.clear();
                    storage_ffi::wal_clear_node(self.id, self.snapshot_index);
                    self.snapshots_installed += 1;
                }
                out.push(RpcMessage::InstallSnapshotResp {
                    from: self.id,
                    to: from,
                    term: self.current_term,
                    chunk_idx,
                    done,
                    last_included_index,
                });
            }
            RpcMessage::InstallSnapshotResp {
                from,
                term,
                chunk_idx,
                done,
                last_included_index,
                ..
            } => {
                if term > self.current_term {
                    self.set_term(term);
                    return;
                }
                if self.role != Role::Leader || term != self.current_term {
                    return;
                }
                let p = from as usize;
                if done {
                    self.match_index[p] = self.match_index[p].max(last_included_index);
                    self.next_index[p] = self.match_index[p] + 1;
                    self.inflight_snap_chunk[p] = 0;
                    self.advance_leader_commit(out);
                    self.send_replication_to(from, out);
                } else {
                    self.inflight_snap_chunk[p] = chunk_idx + 1;
                    self.send_replication_to(from, out);
                }
            }
        }
    }
}
