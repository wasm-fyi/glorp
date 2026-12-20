#include "raft_node.hpp"

namespace raft {

namespace {

inline uint32_t popcount32(uint32_t x) {
    uint32_t c = 0;
    while (x) {
        x &= (x - 1u);
        ++c;
    }
    return c;
}

}  // namespace

RaftNode::RaftNode()
    : id_(0),
      num_nodes_(0),
      cfg_(),
      rng_(1),
      current_term_(0),
      voted_for_(-1),
      log_(),
      local_snapshot_(nullptr),
      alive_(false),
      role_(Role::Follower),
      leader_id_(-1),
      commit_index_(0),
      last_applied_(0),
      election_deadline_(0),
      heartbeat_deadline_(0),
      votes_granted_mask_(0),
      fsm_(),
      stats_(),
      observer_(nullptr),
      observer_ctx_(nullptr) {
    memset(next_index_, 0, sizeof(next_index_));
    memset(match_index_, 0, sizeof(match_index_));
    memset(inflight_until_, 0, sizeof(inflight_until_));
}

bool RaftNode::init(uint32_t id,
                    uint32_t num_nodes,
                    uint64_t seed,
                    const RaftConfig& cfg,
                    ApplyObserver observer,
                    void* observer_ctx) {
    id_ = id;
    num_nodes_ = num_nodes;
    cfg_ = cfg;
    rng_ = SplitMix64(seed ^ (static_cast<uint64_t>(id + 1u) * 0xD6E8FEB86659FD93ULL));
    observer_ = observer;
    observer_ctx_ = observer_ctx;

    if (!log_.init(cfg.log_capacity)) {
        return false;
    }
    local_snapshot_ = static_cast<SnapshotData*>(glorp_calloc(1, sizeof(SnapshotData)));
    if (!local_snapshot_) {
        return false;
    }

    current_term_ = 0;
    voted_for_ = -1;
    alive_ = true;
    role_ = Role::Follower;
    leader_id_ = -1;
    commit_index_ = 0;
    last_applied_ = 0;
    votes_granted_mask_ = 0;
    heartbeat_deadline_ = 0;
    election_deadline_ = random_election_timeout();

    memset(next_index_, 0, sizeof(next_index_));
    memset(match_index_, 0, sizeof(match_index_));
    memset(inflight_until_, 0, sizeof(inflight_until_));
    memset(&stats_, 0, sizeof(stats_));
    fsm_.reset();
    return true;
}

uint32_t RaftNode::random_election_timeout() {
    return rng_.range_inclusive(cfg_.election_min_ticks, cfg_.election_max_ticks);
}

void RaftNode::step_down(uint32_t new_term) {
    if (new_term > current_term_) {
        current_term_ = new_term;
        voted_for_ = -1;
    }
    role_ = Role::Follower;
    leader_id_ = -1;
    votes_granted_mask_ = 0;
}

void RaftNode::start_election(uint64_t now, Network& net) {
    role_ = Role::Candidate;
    ++current_term_;
    voted_for_ = static_cast<int32_t>(id_);
    leader_id_ = -1;
    votes_granted_mask_ = (1u << id_);
    election_deadline_ = now + random_election_timeout();
    ++stats_.elections_started;

    RpcMessage msg;
    msg.kind = RpcKind::RequestVoteReq;
    msg.u.rv_req.term = current_term_;
    msg.u.rv_req.candidate_id = id_;
    msg.u.rv_req.last_log_index = log_.last_index();
    msg.u.rv_req.last_log_term = log_.last_term();

    for (uint32_t p = 0; p < num_nodes_; ++p) {
        if (p == id_) continue;
        net.send(now, id_, p, msg);
    }
}

void RaftNode::become_leader(uint64_t now, Network& net) {
    role_ = Role::Leader;
    leader_id_ = static_cast<int32_t>(id_);
    ++stats_.leaders_elected;

    for (uint32_t p = 0; p < num_nodes_; ++p) {
        next_index_[p] = log_.last_index() + 1u;
        match_index_[p] = 0u;
        inflight_until_[p] = 0u;
    }
    match_index_[id_] = log_.last_index();

    // Raft §8: append a no-op entry in current_term to immediately commit prior-term entries
    if (log_.free_slots() >= 2u) {
        LogEntry noop;
        noop.index = log_.last_index() + 1u;
        noop.term = current_term_;
        noop.op = static_cast<uint8_t>(OpKind::OP_NOOP);
        noop.flags = 0;
        noop.client_seq = 0;
        noop.key = 0;
        noop.val = 0;
        noop.expected_val = 0;
        noop.hash = compute_entry_hash(log_.hash_at(log_.last_index()), noop);
        if (log_.append(noop)) {
            match_index_[id_] = log_.last_index();
            next_index_[id_] = log_.last_index() + 1u;
        }
    }

    heartbeat_deadline_ = now + cfg_.heartbeat_ticks;
    broadcast_replication(now, net, true);
}

void RaftNode::send_replication(uint64_t now, uint32_t peer, Network& net, bool force_heartbeat) {
    if (peer == id_ || peer >= num_nodes_) return;

    if (next_index_[peer] <= log_.base_index()) {
        // Lagging follower needs compacted entries -> send InstallSnapshot
        SnapshotData* copy = static_cast<SnapshotData*>(glorp_malloc(sizeof(SnapshotData)));
        if (!copy) return;
        memcpy(copy, local_snapshot_, sizeof(SnapshotData));

        RpcMessage msg;
        msg.kind = RpcKind::InstallSnapshotReq;
        msg.u.snap_req.term = current_term_;
        msg.u.snap_req.leader_id = id_;
        msg.u.snap_req.last_included_index = local_snapshot_->last_included_index;
        msg.u.snap_req.last_included_term = local_snapshot_->last_included_term;
        msg.u.snap_req.last_included_hash = local_snapshot_->last_included_hash;
        msg.u.snap_req.state_digest = local_snapshot_->state_digest;
        msg.u.snap_req.snapshot = copy;

        inflight_until_[peer] = now + cfg_.inflight_timeout_ticks;
        ++stats_.snapshots_sent;
        net.send(now, id_, peer, msg);
        return;
    }

    uint32_t next_idx = next_index_[peer];
    if (next_idx > log_.last_index() + 1u) {
        next_idx = log_.last_index() + 1u;
        next_index_[peer] = next_idx;
    }
    uint32_t prev_idx = next_idx - 1u;
    uint32_t prev_term = 0;
    if (!log_.term_at(prev_idx, prev_term)) {
        // Fallback if compacted concurrently
        next_index_[peer] = log_.base_index();
        send_replication(now, peer, net, force_heartbeat);
        return;
    }

    uint32_t count = 0;
    if (next_idx <= log_.last_index()) {
        uint32_t avail = log_.last_index() - next_idx + 1u;
        count = (avail < MAX_APPEND_BATCH) ? avail : MAX_APPEND_BATCH;
    }

    if (count == 0 && !force_heartbeat) {
        return;
    }

    RpcMessage msg;
    msg.kind = RpcKind::AppendEntriesReq;
    msg.u.ae_req.term = current_term_;
    msg.u.ae_req.leader_id = id_;
    msg.u.ae_req.prev_log_index = prev_idx;
    msg.u.ae_req.prev_log_term = prev_term;
    msg.u.ae_req.leader_commit = commit_index_;
    msg.u.ae_req.entry_count = count;

    for (uint32_t i = 0; i < count; ++i) {
        const LogEntry* e = log_.entry_at(next_idx + i);
        if (!e) {
            msg.u.ae_req.entry_count = i;
            break;
        }
        msg.u.ae_req.entries[i] = *e;
    }

    inflight_until_[peer] = now + cfg_.inflight_timeout_ticks;
    ++stats_.append_entries_sent;
    net.send(now, id_, peer, msg);
}

void RaftNode::broadcast_replication(uint64_t now, Network& net, bool force_heartbeat) {
    for (uint32_t p = 0; p < num_nodes_; ++p) {
        if (p == id_) continue;
        if (force_heartbeat || now >= inflight_until_[p]) {
            send_replication(now, p, net, force_heartbeat);
        }
    }
}

void RaftNode::tick(uint64_t now, Network& net) {
    if (!alive_) return;

    if (role_ == Role::Leader) {
        if (now >= heartbeat_deadline_) {
            heartbeat_deadline_ = now + cfg_.heartbeat_ticks;
            broadcast_replication(now, net, true);
        } else {
            for (uint32_t p = 0; p < num_nodes_; ++p) {
                if (p == id_) continue;
                if (now >= inflight_until_[p] &&
                    (next_index_[p] <= log_.last_index() || next_index_[p] <= log_.base_index())) {
                    send_replication(now, p, net, false);
                }
            }
        }
    } else {
        if (now >= election_deadline_) {
            start_election(now, net);
        }
    }
}

bool RaftNode::propose(uint64_t now,
                       OpKind op,
                       uint32_t key,
                       int64_t val,
                       int64_t expected_val,
                       uint16_t client_seq,
                       Network& net,
                       uint32_t* out_index) {
    if (!alive_ || role_ != Role::Leader) {
        return false;
    }
    if (log_.free_slots() < 4u) {
        apply_committed();
        maybe_compact();
        if (log_.free_slots() < 4u) {
            return false;
        }
    }

    LogEntry e;
    e.index = log_.last_index() + 1u;
    e.term = current_term_;
    e.op = static_cast<uint8_t>(op);
    e.flags = 0;
    e.client_seq = client_seq;
    e.key = key;
    e.val = val;
    e.expected_val = expected_val;
    e.hash = compute_entry_hash(log_.hash_at(log_.last_index()), e);

    if (!log_.append(e)) {
        return false;
    }

    match_index_[id_] = log_.last_index();
    next_index_[id_] = log_.last_index() + 1u;
    if (out_index) *out_index = e.index;

    // Pipeline replication to peers without active in-flight RPCs
    for (uint32_t p = 0; p < num_nodes_; ++p) {
        if (p == id_) continue;
        if (now >= inflight_until_[p]) {
            send_replication(now, p, net, false);
        }
    }
    return true;
}

void RaftNode::advance_leader_commit() {
    uint32_t quorum = (num_nodes_ / 2u) + 1u;
    for (uint32_t n = log_.last_index(); n > commit_index_; --n) {
        uint32_t t = 0;
        if (!log_.term_at(n, t)) break;
        // Raft §5.4.2: leader may ONLY directly commit entries from its current term
        if (t != current_term_) continue;

        uint32_t replicated = 0;
        for (uint32_t p = 0; p < num_nodes_; ++p) {
            if (match_index_[p] >= n) {
                ++replicated;
            }
        }
        if (replicated >= quorum) {
            commit_index_ = n;
            apply_committed();
            maybe_compact();
            break;
        }
    }
}

void RaftNode::apply_committed() {
    if (last_applied_ < log_.base_index()) {
        last_applied_ = log_.base_index();
    }
    while (last_applied_ < commit_index_) {
        uint32_t next_idx = last_applied_ + 1u;
        const LogEntry* e = log_.entry_at(next_idx);
        if (!e) break;
        fsm_.apply(*e);
        last_applied_ = next_idx;
        ++stats_.entries_applied;
        if (observer_) {
            observer_(observer_ctx_, id_, *e);
        }
    }
}

void RaftNode::maybe_compact() {
    if (cfg_.snapshot_threshold == 0) return;
    if (last_applied_ <= log_.base_index()) return;
    uint32_t uncompacted = last_applied_ - log_.base_index();
    if (uncompacted < cfg_.snapshot_threshold) return;

    // On a leader, briefly defer compaction if a healthy peer is just a few entries behind
    // so normal in-flight replication finishes without unnecessary InstallSnapshot RPCs.
    if (role_ == Role::Leader && cfg_.snapshot_trailing > 0 &&
        uncompacted < cfg_.snapshot_threshold + cfg_.snapshot_trailing * 2u) {
        for (uint32_t p = 0; p < num_nodes_; ++p) {
            if (p == id_) continue;
            if (match_index_[p] < last_applied_ &&
                match_index_[p] + cfg_.snapshot_trailing >= last_applied_) {
                return;
            }
        }
    }

    uint32_t snap_idx = last_applied_;
    uint32_t snap_term = 0;
    if (!log_.term_at(snap_idx, snap_term)) return;
    uint64_t snap_hash = log_.hash_at(snap_idx);

    fsm_.serialize_snapshot(*local_snapshot_, snap_idx, snap_term, snap_hash);
    if (log_.compact_to(snap_idx, snap_term, snap_hash)) {
        ++stats_.snapshots_taken;
    }
}

void RaftNode::crash() {
    alive_ = false;
}

void RaftNode::restart(uint64_t now) {
    alive_ = true;
    role_ = Role::Follower;
    leader_id_ = -1;
    votes_granted_mask_ = 0;
    heartbeat_deadline_ = 0;
    election_deadline_ = now + random_election_timeout();

    memset(next_index_, 0, sizeof(next_index_));
    memset(match_index_, 0, sizeof(match_index_));
    memset(inflight_until_, 0, sizeof(inflight_until_));

    // Recover state machine from persisted snapshot, then await leader commit to replay suffix
    if (log_.base_index() > 0 && local_snapshot_->last_included_index == log_.base_index()) {
        if (!fsm_.restore_snapshot(*local_snapshot_)) {
            ++stats_.snapshot_corruptions;
            fsm_.reset();
        }
        commit_index_ = log_.base_index();
        last_applied_ = log_.base_index();
    } else {
        fsm_.reset();
        commit_index_ = 0;
        last_applied_ = 0;
    }
}

void RaftNode::handle_message(uint64_t now, uint32_t from, const RpcMessage& msg, Network& net) {
    if (!alive_) return;
    switch (msg.kind) {
        case RpcKind::RequestVoteReq:
            handle_request_vote(now, from, msg.u.rv_req, net);
            break;
        case RpcKind::RequestVoteResp:
            handle_request_vote_resp(now, from, msg.u.rv_resp, net);
            break;
        case RpcKind::AppendEntriesReq:
            handle_append_entries(now, from, msg.u.ae_req, net);
            break;
        case RpcKind::AppendEntriesResp:
            handle_append_entries_resp(now, from, msg.u.ae_resp, net);
            break;
        case RpcKind::InstallSnapshotReq:
            handle_install_snapshot(now, from, msg.u.snap_req, net);
            break;
        case RpcKind::InstallSnapshotResp:
            handle_install_snapshot_resp(now, from, msg.u.snap_resp, net);
            break;
    }
}

void RaftNode::handle_request_vote(uint64_t now, uint32_t from, const RequestVoteReq& req, Network& net) {
    if (req.term > current_term_) {
        step_down(req.term);
    }

    uint8_t grant = 0;
    if (req.term == current_term_) {
        bool can_vote = (voted_for_ == -1 || voted_for_ == static_cast<int32_t>(req.candidate_id));
        bool up_to_date = (req.last_log_term > log_.last_term()) ||
                          (req.last_log_term == log_.last_term() &&
                           req.last_log_index >= log_.last_index());
        if (can_vote && up_to_date) {
            voted_for_ = static_cast<int32_t>(req.candidate_id);
            election_deadline_ = now + random_election_timeout();
            grant = 1;
            ++stats_.votes_granted;
        } else {
            ++stats_.votes_rejected;
        }
    } else {
        ++stats_.votes_rejected;
    }

    RpcMessage reply;
    reply.kind = RpcKind::RequestVoteResp;
    reply.u.rv_resp.term = current_term_;
    reply.u.rv_resp.voter_id = id_;
    reply.u.rv_resp.vote_granted = grant;
    net.send(now, id_, from, reply);
}

void RaftNode::handle_request_vote_resp(uint64_t now, uint32_t from, const RequestVoteResp& resp, Network& net) {
    (void)from;
    if (resp.term > current_term_) {
        step_down(resp.term);
        return;
    }
    if (role_ != Role::Candidate || resp.term != current_term_) {
        return;
    }
    if (resp.vote_granted) {
        votes_granted_mask_ |= (1u << resp.voter_id);
        uint32_t quorum = (num_nodes_ / 2u) + 1u;
        if (popcount32(votes_granted_mask_) >= quorum) {
            become_leader(now, net);
        }
    }
}

void RaftNode::handle_append_entries(uint64_t now, uint32_t from, const AppendEntriesReq& req, Network& net) {
    RpcMessage reply;
    reply.kind = RpcKind::AppendEntriesResp;
    reply.u.ae_resp.follower_id = id_;
    reply.u.ae_resp.success = 0;
    reply.u.ae_resp.match_index = 0;
    reply.u.ae_resp.conflict_term = 0;
    reply.u.ae_resp.conflict_index = 0;
    reply.u.ae_resp.req_prev_index = req.prev_log_index;
    reply.u.ae_resp.req_entry_count = req.entry_count;

    if (req.term < current_term_) {
        reply.u.ae_resp.term = current_term_;
        ++stats_.append_entries_rejected;
        net.send(now, id_, from, reply);
        return;
    }

    if (req.term > current_term_ || role_ != Role::Follower) {
        step_down(req.term);
    }
    leader_id_ = static_cast<int32_t>(req.leader_id);
    election_deadline_ = now + random_election_timeout();
    reply.u.ae_resp.term = current_term_;

    uint32_t start_entry = 0;
    if (req.prev_log_index < log_.base_index()) {
        // Delayed AppendEntries whose prefix was already compacted
        uint32_t last_in_req = req.prev_log_index + req.entry_count;
        if (last_in_req <= log_.base_index()) {
            reply.u.ae_resp.success = 1;
            reply.u.ae_resp.match_index = log_.base_index();
            net.send(now, id_, from, reply);
            return;
        }
        uint32_t base_off = log_.base_index() - req.prev_log_index - 1u;
        if (req.entries[base_off].term != log_.base_term()) {
            ++stats_.append_entries_rejected;
            reply.u.ae_resp.conflict_term = log_.base_term();
            reply.u.ae_resp.conflict_index = log_.base_index() + 1u;
            net.send(now, id_, from, reply);
            return;
        }
        start_entry = base_off + 1u;
    } else if (req.prev_log_index > log_.last_index()) {
        // Log is too short
        ++stats_.append_entries_rejected;
        reply.u.ae_resp.conflict_term = 0;
        reply.u.ae_resp.conflict_index = log_.last_index() + 1u;
        net.send(now, id_, from, reply);
        return;
    } else {
        uint32_t my_prev_term = 0;
        log_.term_at(req.prev_log_index, my_prev_term);
        if (my_prev_term != req.prev_log_term) {
            ++stats_.append_entries_rejected;
            reply.u.ae_resp.conflict_term = my_prev_term;
            reply.u.ae_resp.conflict_index =
                log_.find_first_index_of_term(my_prev_term, req.prev_log_index);
            net.send(now, id_, from, reply);
            return;
        }
    }

    uint32_t last_matched = req.prev_log_index;
    if (last_matched < log_.base_index()) {
        last_matched = log_.base_index();
    }

    for (uint32_t i = start_entry; i < req.entry_count; ++i) {
        const LogEntry& e = req.entries[i];
        if (e.index <= log_.base_index()) {
            last_matched = log_.base_index();
            continue;
        }
        if (e.index <= log_.last_index()) {
            uint32_t existing_term = 0;
            log_.term_at(e.index, existing_term);
            if (existing_term != e.term) {
                uint32_t removed = log_.truncate_from(e.index);
                ++stats_.conflict_rollbacks;
                stats_.entries_truncated += removed;
            } else {
                // Already matches — preserve existing suffix (critical for reordered RPCs)
                last_matched = e.index;
                continue;
            }
        }

        if (log_.free_slots() == 0) {
            apply_committed();
            maybe_compact();
            if (log_.free_slots() == 0) {
                break;
            }
        }

        uint64_t expected_hash = compute_entry_hash(log_.hash_at(e.index - 1u), e);
        if (expected_hash != e.hash) {
            ++stats_.hash_mismatches;
            break;
        }

        if (!log_.append(e)) {
            break;
        }
        last_matched = e.index;
    }

    if (req.leader_commit > commit_index_) {
        uint32_t new_commit = (req.leader_commit < last_matched) ? req.leader_commit : last_matched;
        if (new_commit > log_.last_index()) {
            new_commit = log_.last_index();
        }
        if (new_commit > commit_index_) {
            commit_index_ = new_commit;
            apply_committed();
            maybe_compact();
        }
    }

    reply.u.ae_resp.success = 1;
    reply.u.ae_resp.match_index = last_matched;
    net.send(now, id_, from, reply);
}

void RaftNode::handle_append_entries_resp(uint64_t now, uint32_t from, const AppendEntriesResp& resp, Network& net) {
    if (resp.term > current_term_) {
        step_down(resp.term);
        return;
    }
    if (role_ != Role::Leader || resp.term != current_term_) {
        return;
    }

    inflight_until_[from] = 0;

    if (resp.success) {
        if (resp.match_index > match_index_[from]) {
            match_index_[from] = resp.match_index;
        }
        if (match_index_[from] + 1u > next_index_[from]) {
            next_index_[from] = match_index_[from] + 1u;
        }
        advance_leader_commit();
        if (next_index_[from] <= log_.last_index()) {
            send_replication(now, from, net, false);
        }
    } else {
        // Ignore stale rejections for already-replicated prefixes or older probes
        if (resp.req_prev_index < match_index_[from]) {
            return;
        }
        if (next_index_[from] != resp.req_prev_index + 1u) {
            return;
        }

        ++stats_.fast_rollbacks;
        uint32_t new_next = 1u;
        if (resp.conflict_term == 0) {
            new_next = resp.conflict_index;
        } else {
            uint32_t last_in_term = log_.find_last_index_of_term(resp.conflict_term);
            if (last_in_term > 0) {
                new_next = last_in_term + 1u;
            } else {
                new_next = resp.conflict_index;
            }
        }
        if (new_next >= next_index_[from] && next_index_[from] > 1u) {
            new_next = next_index_[from] - 1u;
        }
        if (new_next < 1u) new_next = 1u;
        if (new_next > log_.last_index() + 1u) new_next = log_.last_index() + 1u;

        next_index_[from] = new_next;
        send_replication(now, from, net, true);
    }
}

void RaftNode::handle_install_snapshot(uint64_t now, uint32_t from, const InstallSnapshotReq& req, Network& net) {
    RpcMessage reply;
    reply.kind = RpcKind::InstallSnapshotResp;
    reply.u.snap_resp.follower_id = id_;
    reply.u.snap_resp.last_included_index = commit_index_;
    reply.u.snap_resp.installed = 0;

    if (req.term < current_term_) {
        reply.u.snap_resp.term = current_term_;
        net.send(now, id_, from, reply);
        return;
    }

    if (req.term > current_term_ || role_ != Role::Follower) {
        step_down(req.term);
    }
    leader_id_ = static_cast<int32_t>(req.leader_id);
    election_deadline_ = now + random_election_timeout();
    reply.u.snap_resp.term = current_term_;

    if (!req.snapshot || req.last_included_index <= commit_index_ ||
        req.last_included_index <= log_.base_index()) {
        reply.u.snap_resp.last_included_index = commit_index_;
        net.send(now, id_, from, reply);
        return;
    }

    if (!fsm_.restore_snapshot(*req.snapshot)) {
        ++stats_.snapshot_corruptions;
        net.send(now, id_, from, reply);
        return;
    }

    memcpy(local_snapshot_, req.snapshot, sizeof(SnapshotData));
    log_.install_snapshot(req.last_included_index, req.last_included_term, req.last_included_hash);
    commit_index_ = req.last_included_index;
    last_applied_ = req.last_included_index;
    ++stats_.snapshots_installed;

    reply.u.snap_resp.last_included_index = req.last_included_index;
    reply.u.snap_resp.installed = 1;
    net.send(now, id_, from, reply);
}

void RaftNode::handle_install_snapshot_resp(uint64_t now, uint32_t from, const InstallSnapshotResp& resp, Network& net) {
    if (resp.term > current_term_) {
        step_down(resp.term);
        return;
    }
    if (role_ != Role::Leader || resp.term != current_term_) {
        return;
    }

    inflight_until_[from] = 0;
    if (resp.last_included_index > match_index_[from]) {
        match_index_[from] = resp.last_included_index;
    }
    if (match_index_[from] + 1u > next_index_[from]) {
        next_index_[from] = match_index_[from] + 1u;
    }
    if (next_index_[from] <= log_.last_index()) {
        send_replication(now, from, net, false);
    }
}

}  // namespace raft
