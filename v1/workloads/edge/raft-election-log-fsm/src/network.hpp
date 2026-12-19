#pragma once

#include "types.hpp"

namespace raft {

struct NetEvent {
    uint64_t deliver_tick;
    uint64_t seq_id;
    uint8_t from;
    uint8_t to;
    RpcMessage msg;
};

struct NetworkConfig {
    uint32_t min_delay = 2;
    uint32_t max_delay = 10;
    uint32_t drop_permille = 0;
    uint32_t reorder_permille = 50;
    uint32_t reorder_extra_delay = 24;
};

class Network {
public:
    Network();

    bool init(uint32_t num_nodes, uint64_t seed, const NetworkConfig& cfg);
    void clear();

    void set_config(const NetworkConfig& cfg) { cfg_ = cfg; }
    const NetworkConfig& config() const { return cfg_; }

    void heal_all();
    void set_can_reach(uint32_t from, uint32_t to, bool reachable);
    void set_partition_groups(const uint8_t groups[MAX_NODES]);
    void isolate_node(uint32_t node, bool isolated);
    bool can_reach(uint32_t from, uint32_t to) const { return reach_[from][to]; }

    void send(uint64_t now, uint32_t from, uint32_t to, const RpcMessage& msg);
    bool peek_tick(uint64_t& out_tick) const;
    bool pop_ready(uint64_t up_to_tick, NetEvent& out);

    static void release_message(RpcMessage& msg);

    uint32_t pending_count() const { return size_; }
    uint32_t packets_sent() const { return packets_sent_; }
    uint32_t packets_delivered() const { return packets_delivered_; }
    uint32_t packets_dropped_loss() const { return packets_dropped_loss_; }
    uint32_t packets_dropped_partition() const { return packets_dropped_partition_; }

private:
    static inline bool earlier(const NetEvent& a, const NetEvent& b) {
        if (a.deliver_tick != b.deliver_tick) return a.deliver_tick < b.deliver_tick;
        return a.seq_id < b.seq_id;
    }

    bool ensure_capacity(uint32_t needed);
    void sift_up(uint32_t idx);
    void sift_down(uint32_t idx);

    uint32_t num_nodes_;
    NetworkConfig cfg_;
    SplitMix64 rng_;
    bool reach_[MAX_NODES][MAX_NODES];

    NetEvent* heap_;
    uint32_t size_;
    uint32_t cap_;
    uint64_t next_seq_;

    uint32_t packets_sent_;
    uint32_t packets_delivered_;
    uint32_t packets_dropped_loss_;
    uint32_t packets_dropped_partition_;
};

}  // namespace raft
