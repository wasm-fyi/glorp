#pragma once

#include "kv_fsm.hpp"
#include "log_ring.hpp"
#include "network.hpp"
#include "types.hpp"

namespace raft {

struct RaftConfig {
    uint32_t election_min_ticks = 140;
    uint32_t election_max_ticks = 280;
    uint32_t heartbeat_ticks = 35;
    uint32_t inflight_timeout_ticks = 45;
    uint32_t snapshot_threshold = 96;
    uint32_t snapshot_trailing = 16;
    uint32_t log_capacity = DEFAULT_LOG_CAP;
};

using ApplyObserver = void (*)(void* ctx, uint32_t node_id, const LogEntry& entry);

class RaftNode {
public:
    RaftNode();

    bool init(uint32_t id,
              uint32_t num_nodes,
              uint64_t seed,
              const RaftConfig& cfg,
              ApplyObserver observer,
              void* observer_ctx);

    void tick(uint64_t now, Network& net);
    void handle_message(uint64_t now, uint32_t from, const RpcMessage& msg, Network& net);

    bool propose(uint64_t now,
                 OpKind op,
                 uint32_t key,
                 int64_t val,
                 int64_t expected_val,
                 uint16_t client_seq,
                 Network& net,
                 uint32_t* out_index = nullptr);

    void crash();
    void restart(uint64_t now);

    inline uint32_t id() const { return id_; }
    inline bool alive() const { return alive_; }
    inline Role role() const { return role_; }
    inline uint32_t current_term() const { return current_term_; }
    inline int32_t voted_for() const { return voted_for_; }
    inline int32_t leader_id() const { return leader_id_; }
    inline uint32_t commit_index() const { return commit_index_; }
    inline uint32_t last_applied() const { return last_applied_; }
    inline uint32_t next_index(uint32_t peer) const { return next_index_[peer]; }
    inline uint32_t match_index(uint32_t peer) const { return match_index_[peer]; }
    inline const LogRing& log() const { return log_; }
    inline const KvFsm& fsm() const { return fsm_; }
    inline const NodeStats& stats() const { return stats_; }

private:
    uint32_t random_election_timeout();
    void step_down(uint32_t new_term);
    void start_election(uint64_t now, Network& net);
    void become_leader(uint64_t now, Network& net);

    void send_replication(uint64_t now, uint32_t peer, Network& net, bool force_heartbeat);
    void broadcast_replication(uint64_t now, Network& net, bool force_heartbeat);
    void advance_leader_commit();
    void apply_committed();
    void maybe_compact();

    void handle_request_vote(uint64_t now, uint32_t from, const RequestVoteReq& req, Network& net);
    void handle_request_vote_resp(uint64_t now, uint32_t from, const RequestVoteResp& resp, Network& net);
    void handle_append_entries(uint64_t now, uint32_t from, const AppendEntriesReq& req, Network& net);
    void handle_append_entries_resp(uint64_t now, uint32_t from, const AppendEntriesResp& resp, Network& net);
    void handle_install_snapshot(uint64_t now, uint32_t from, const InstallSnapshotReq& req, Network& net);
    void handle_install_snapshot_resp(uint64_t now, uint32_t from, const InstallSnapshotResp& resp, Network& net);

    uint32_t id_;
    uint32_t num_nodes_;
    RaftConfig cfg_;
    SplitMix64 rng_;

    // Persistent Raft state
    uint32_t current_term_;
    int32_t voted_for_;
    LogRing log_;
    SnapshotData* local_snapshot_;

    // Volatile Raft state
    bool alive_;
    Role role_;
    int32_t leader_id_;
    uint32_t commit_index_;
    uint32_t last_applied_;
    uint64_t election_deadline_;
    uint64_t heartbeat_deadline_;
    uint32_t votes_granted_mask_;

    // Leader-only volatile state
    uint32_t next_index_[MAX_NODES];
    uint32_t match_index_[MAX_NODES];
    uint64_t inflight_until_[MAX_NODES];

    KvFsm fsm_;
    NodeStats stats_;
    ApplyObserver observer_;
    void* observer_ctx_;
};

}  // namespace raft
