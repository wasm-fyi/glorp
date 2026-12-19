#include "cluster.hpp"
#include "types.hpp"

namespace {

struct PackedSummary {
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
    uint32_t converged_nodes;
    uint64_t final_kv_digest;
    uint64_t final_log_hash;
    uint64_t total_applied_ops;
    uint64_t total_cas_successes;
};

static_assert(sizeof(PackedSummary) == 96, "PackedSummary must have zero padding");

inline uint64_t hash_summary(uint64_t acc, const raft::ScenarioSummary& s) {
    PackedSummary p;
    p.scenario_id = s.scenario_id;
    p.num_nodes = s.num_nodes;
    p.final_term = s.final_term;
    p.final_commit_index = s.final_commit_index;
    p.elections_started = s.elections_started;
    p.leaders_elected = s.leaders_elected;
    p.conflict_rollbacks = s.conflict_rollbacks;
    p.fast_rollbacks = s.fast_rollbacks;
    p.entries_truncated = s.entries_truncated;
    p.snapshots_taken = s.snapshots_taken;
    p.snapshots_installed = s.snapshots_installed;
    p.packets_sent = s.packets_sent;
    p.packets_delivered = s.packets_delivered;
    p.packets_dropped_loss = s.packets_dropped_loss;
    p.packets_dropped_partition = s.packets_dropped_partition;
    p.converged_nodes = s.converged_nodes;
    p.final_kv_digest = s.final_kv_digest;
    p.final_log_hash = s.final_log_hash;
    p.total_applied_ops = s.total_applied_ops;
    p.total_cas_successes = s.total_cas_successes;

    uint8_t buf[sizeof(uint64_t) + sizeof(PackedSummary)];
    memcpy(buf, &acc, sizeof(uint64_t));
    memcpy(buf + sizeof(uint64_t), &p, sizeof(PackedSummary));
    return XXH3_64bits(buf, sizeof(buf));
}

inline void assert_invariants(const raft::ScenarioSummary& s) {
    if (s.safety_violations != 0) __builtin_trap();
    if (s.converged_nodes != s.num_nodes) __builtin_trap();
    if (s.elections_started == 0 || s.leaders_elected == 0) __builtin_trap();
    if (s.final_commit_index == 0) __builtin_trap();
    if (s.final_kv_digest == 0 || s.final_log_hash == 0) __builtin_trap();

    if (s.scenario_id == 1) {
        if (s.snapshots_taken == 0) __builtin_trap();
    } else if (s.scenario_id == 2) {
        if (s.leaders_elected < 4) __builtin_trap();
    } else if (s.scenario_id == 3) {
        if (s.conflict_rollbacks == 0 || s.fast_rollbacks == 0 || s.entries_truncated == 0) {
            __builtin_trap();
        }
    } else if (s.scenario_id == 4) {
        if (s.packets_dropped_loss == 0 || s.snapshots_installed < 2) {
            __builtin_trap();
        }
    }
}

}  // namespace

extern "C" __attribute__((used, noinline, optnone))
unsigned __int128 __multi3(unsigned __int128 a, unsigned __int128 b) {
    uint64_t a_lo = static_cast<uint64_t>(a);
    uint64_t a_hi = static_cast<uint64_t>(a >> 64);
    uint64_t b_lo = static_cast<uint64_t>(b);
    uint64_t b_hi = static_cast<uint64_t>(b >> 64);

    uint64_t al0 = a_lo & 0xffffffffULL;
    uint64_t al1 = a_lo >> 32;
    uint64_t bl0 = b_lo & 0xffffffffULL;
    uint64_t bl1 = b_lo >> 32;

    uint64_t p00 = al0 * bl0;
    uint64_t p01 = al0 * bl1;
    uint64_t p10 = al1 * bl0;
    uint64_t p11 = al1 * bl1;

    uint64_t mid = (p00 >> 32) + (p01 & 0xffffffffULL) + (p10 & 0xffffffffULL);
    uint64_t lo = (p00 & 0xffffffffULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
    hi += a_lo * b_hi + a_hi * b_lo;
    return (static_cast<unsigned __int128>(hi) << 64) | lo;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    uint64_t digest = 0x5241465446534D31ULL;  // "RAFTFSM1"
    const uint64_t base_seed = 0xC0FFEE5EEDB00571ULL;

    // Run 2 deterministic multi-scenario Raft consensus epochs
    constexpr uint32_t kEpochs = 2;
    for (uint32_t epoch = 0; epoch < kEpochs; ++epoch) {
        uint64_t eseed = base_seed ^ (static_cast<uint64_t>(epoch + 1u) * 0x9E3779B97F4A7C15ULL);

        glorp_heap_reset();
        raft::ScenarioSummary s1 = raft::run_scenario_1_normal_and_compaction(eseed ^ 0x1001ULL);
        assert_invariants(s1);
        digest = hash_summary(digest, s1);

        glorp_heap_reset();
        raft::ScenarioSummary s2 = raft::run_scenario_2_leader_failover_crashes(eseed ^ 0x2002ULL);
        assert_invariants(s2);
        digest = hash_summary(digest, s2);

        glorp_heap_reset();
        raft::ScenarioSummary s3 = raft::run_scenario_3_split_brain_rollback(eseed ^ 0x3003ULL);
        assert_invariants(s3);
        digest = hash_summary(digest, s3);

        glorp_heap_reset();
        raft::ScenarioSummary s4 = raft::run_scenario_4_lossy_network_snapshot(eseed ^ 0x4004ULL);
        assert_invariants(s4);
        digest = hash_summary(digest, s4);
    }

    return digest;
}
