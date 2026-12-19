#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "glorp_shim.h"

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
#pragma clang diagnostic ignored "-Wunused-parameter"
#include "xxhash.h"
#pragma clang diagnostic pop

namespace raft {

static constexpr uint32_t MAX_NODES = 7;
static constexpr uint32_t MAX_APPEND_BATCH = 16;
static constexpr uint32_t KV_CAPACITY = 256;
static constexpr uint32_t DEFAULT_LOG_CAP = 512;

enum class Role : uint8_t {
    Follower = 0,
    Candidate = 1,
    Leader = 2,
};

enum class OpKind : uint8_t {
    OP_NOOP = 0,
    OP_PUT = 1,
    OP_ADD = 2,
    OP_CAS = 3,
    OP_DEL = 4,
};

struct SplitMix64 {
    uint64_t state;

    explicit SplitMix64(uint64_t seed = 0x243F6A8885A308D3ULL) : state(seed) {}

    inline uint64_t next_u64() {
        uint64_t z = (state += 0x9E3779B97F4A7C15ULL);
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
        return z ^ (z >> 31);
    }

    inline uint32_t next_u32() {
        return static_cast<uint32_t>(next_u64() >> 32);
    }

    inline uint32_t range(uint32_t bound) {
        if (bound <= 1) return 0;
        return static_cast<uint32_t>(next_u64() % bound);
    }

    inline uint32_t range_inclusive(uint32_t lo, uint32_t hi) {
        if (hi <= lo) return lo;
        return lo + range(hi - lo + 1);
    }
};

struct LogEntry {
    uint32_t index;
    uint32_t term;
    uint8_t op;
    uint8_t flags;
    uint16_t client_seq;
    uint32_t key;
    int64_t val;
    int64_t expected_val;
    uint64_t hash;

    inline bool payload_equals(const LogEntry& o) const {
        return index == o.index &&
               term == o.term &&
               op == o.op &&
               flags == o.flags &&
               client_seq == o.client_seq &&
               key == o.key &&
               val == o.val &&
               expected_val == o.expected_val &&
               hash == o.hash;
    }
};

struct EntryHashInput {
    uint64_t prev_hash;
    uint32_t index;
    uint32_t term;
    uint32_t op_meta;
    uint32_t key;
    int64_t val;
    int64_t expected_val;
};

static_assert(sizeof(EntryHashInput) == 40, "EntryHashInput must be tightly packed");

inline uint64_t compute_entry_hash(uint64_t prev_hash, const LogEntry& e) {
    EntryHashInput in;
    in.prev_hash = prev_hash;
    in.index = e.index;
    in.term = e.term;
    in.op_meta = static_cast<uint32_t>(e.op) |
                 (static_cast<uint32_t>(e.flags) << 8) |
                 (static_cast<uint32_t>(e.client_seq) << 16);
    in.key = e.key;
    in.val = e.val;
    in.expected_val = e.expected_val;
    return XXH3_64bits(&in, sizeof(in));
}

struct KvSnapEntry {
    uint32_t key;
    uint32_t version;
    int64_t value;
};

static_assert(sizeof(KvSnapEntry) == 16, "KvSnapEntry must be tightly packed");

struct SnapshotData {
    uint32_t last_included_index;
    uint32_t last_included_term;
    uint64_t last_included_hash;
    uint64_t state_digest;
    uint64_t applied_ops;
    uint64_t cas_successes;
    uint64_t cas_failures;
    uint32_t entry_count;
    uint32_t reserved;
    KvSnapEntry entries[KV_CAPACITY];
};

enum class RpcKind : uint8_t {
    RequestVoteReq = 0,
    RequestVoteResp = 1,
    AppendEntriesReq = 2,
    AppendEntriesResp = 3,
    InstallSnapshotReq = 4,
    InstallSnapshotResp = 5,
};

struct RequestVoteReq {
    uint32_t term;
    uint32_t candidate_id;
    uint32_t last_log_index;
    uint32_t last_log_term;
};

struct RequestVoteResp {
    uint32_t term;
    uint32_t voter_id;
    uint8_t vote_granted;
};

struct AppendEntriesReq {
    uint32_t term;
    uint32_t leader_id;
    uint32_t prev_log_index;
    uint32_t prev_log_term;
    uint32_t leader_commit;
    uint32_t entry_count;
    LogEntry entries[MAX_APPEND_BATCH];
};

struct AppendEntriesResp {
    uint32_t term;
    uint32_t follower_id;
    uint8_t success;
    uint32_t match_index;
    uint32_t conflict_term;
    uint32_t conflict_index;
    uint32_t req_prev_index;
    uint32_t req_entry_count;
};

struct InstallSnapshotReq {
    uint32_t term;
    uint32_t leader_id;
    uint32_t last_included_index;
    uint32_t last_included_term;
    uint64_t last_included_hash;
    uint64_t state_digest;
    SnapshotData* snapshot;
};

struct InstallSnapshotResp {
    uint32_t term;
    uint32_t follower_id;
    uint32_t last_included_index;
    uint8_t installed;
};

struct RpcMessage {
    RpcKind kind;
    union {
        RequestVoteReq rv_req;
        RequestVoteResp rv_resp;
        AppendEntriesReq ae_req;
        AppendEntriesResp ae_resp;
        InstallSnapshotReq snap_req;
        InstallSnapshotResp snap_resp;
    } u;
};

struct NodeStats {
    uint32_t elections_started;
    uint32_t leaders_elected;
    uint32_t votes_granted;
    uint32_t votes_rejected;
    uint32_t append_entries_sent;
    uint32_t append_entries_rejected;
    uint32_t conflict_rollbacks;
    uint32_t fast_rollbacks;
    uint32_t entries_truncated;
    uint32_t snapshots_taken;
    uint32_t snapshots_sent;
    uint32_t snapshots_installed;
    uint32_t entries_applied;
    uint32_t hash_mismatches;
    uint32_t snapshot_corruptions;
};

struct ScenarioSummary {
    uint32_t scenario_id;
    uint32_t num_nodes;
    uint32_t final_term;
    uint32_t final_commit_index;
    uint32_t elections_started;
    uint32_t leaders_elected;
    uint32_t conflict_rollbacks;
    uint32_t fast_rollbacks;
    uint32_t entries_truncated;
    uint32_t snapshots_taken;
    uint32_t snapshots_installed;
    uint32_t packets_sent;
    uint32_t packets_delivered;
    uint32_t packets_dropped_loss;
    uint32_t packets_dropped_partition;
    uint32_t safety_violations;
    uint32_t converged_nodes;
    uint64_t final_kv_digest;
    uint64_t final_log_hash;
    uint64_t total_applied_ops;
    uint64_t total_cas_successes;
};

}  // namespace raft
