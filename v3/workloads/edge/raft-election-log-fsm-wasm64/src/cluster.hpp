#pragma once

#include "network.hpp"
#include "raft_node.hpp"
#include "types.hpp"

namespace raft {

class Cluster {
public:
    Cluster();

    bool init(uint32_t num_nodes,
              uint64_t seed,
              const RaftConfig& raft_cfg,
              const NetworkConfig& net_cfg);

    void step_one_tick();
    void step_ticks(uint32_t count);

    int32_t find_leader_in_partition(const uint8_t* groups = nullptr, uint8_t target_group = 0) const;
    int32_t find_highest_term_leader() const;

    bool submit_client_op(uint32_t target_node, SplitMix64& client_rng, uint32_t keyspace, uint16_t seq);

    void verify_election_safety();
    void verify_log_matching();
    bool check_all_live_converged(uint32_t& out_converged, uint64_t& out_digest, uint64_t& out_log_hash) const;

    ScenarioSummary build_summary(uint32_t scenario_id) const;

    inline uint64_t now() const { return tick_; }
    inline uint32_t num_nodes() const { return num_nodes_; }
    inline RaftNode& node(uint32_t i) { return nodes_[i]; }
    inline const RaftNode& node(uint32_t i) const { return nodes_[i]; }
    inline Network& net() { return net_; }
    inline uint32_t safety_violations() const { return safety_violations_; }

private:
    static constexpr uint32_t MAX_TRACKED_TERMS = 4096;
    static constexpr uint32_t MAX_LEDGER_ENTRIES = 16384;

    static void on_node_apply(void* ctx, uint32_t node_id, const LogEntry& entry);
    void record_applied_entry(uint32_t node_id, const LogEntry& entry);

    uint32_t num_nodes_;
    uint64_t tick_;
    Network net_;
    RaftNode nodes_[MAX_NODES];

    int32_t* term_leader_;
    LogEntry* ledger_;
    uint8_t* ledger_present_;
    uint32_t safety_violations_;
};

ScenarioSummary run_scenario_1_normal_and_compaction(uint64_t seed);
ScenarioSummary run_scenario_2_leader_failover_crashes(uint64_t seed);
ScenarioSummary run_scenario_3_split_brain_rollback(uint64_t seed);
ScenarioSummary run_scenario_4_lossy_network_snapshot(uint64_t seed);

}  // namespace raft
