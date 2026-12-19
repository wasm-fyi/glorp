#include "network.hpp"

namespace raft {

Network::Network()
    : num_nodes_(0),
      cfg_(),
      rng_(1),
      heap_(nullptr),
      size_(0),
      cap_(0),
      next_seq_(1),
      packets_sent_(0),
      packets_delivered_(0),
      packets_dropped_loss_(0),
      packets_dropped_partition_(0) {
    memset(reach_, 0, sizeof(reach_));
}

bool Network::init(uint32_t num_nodes, uint64_t seed, const NetworkConfig& cfg) {
    num_nodes_ = num_nodes;
    cfg_ = cfg;
    rng_ = SplitMix64(seed);
    next_seq_ = 1;
    packets_sent_ = 0;
    packets_delivered_ = 0;
    packets_dropped_loss_ = 0;
    packets_dropped_partition_ = 0;
    clear();
    if (!heap_) {
        if (!ensure_capacity(512)) return false;
    }
    heal_all();
    return true;
}

void Network::release_message(RpcMessage& msg) {
    if (msg.kind == RpcKind::InstallSnapshotReq && msg.u.snap_req.snapshot != nullptr) {
        glorp_free(msg.u.snap_req.snapshot);
        msg.u.snap_req.snapshot = nullptr;
    }
}

void Network::clear() {
    for (uint32_t i = 0; i < size_; ++i) {
        release_message(heap_[i].msg);
    }
    size_ = 0;
}

void Network::heal_all() {
    for (uint32_t i = 0; i < MAX_NODES; ++i) {
        for (uint32_t j = 0; j < MAX_NODES; ++j) {
            reach_[i][j] = (i < num_nodes_ && j < num_nodes_);
        }
    }
}

void Network::set_can_reach(uint32_t from, uint32_t to, bool reachable) {
    if (from < MAX_NODES && to < MAX_NODES) {
        reach_[from][to] = reachable;
    }
}

void Network::set_partition_groups(const uint8_t groups[MAX_NODES]) {
    for (uint32_t i = 0; i < num_nodes_; ++i) {
        for (uint32_t j = 0; j < num_nodes_; ++j) {
            reach_[i][j] = (groups[i] == groups[j]);
        }
    }
}

void Network::isolate_node(uint32_t node, bool isolated) {
    if (node >= num_nodes_) return;
    for (uint32_t i = 0; i < num_nodes_; ++i) {
        if (i == node) continue;
        reach_[node][i] = !isolated;
        reach_[i][node] = !isolated;
    }
}

bool Network::ensure_capacity(uint32_t needed) {
    if (needed <= cap_) return true;
    uint32_t new_cap = (cap_ == 0) ? 512u : cap_ * 2u;
    while (new_cap < needed) new_cap *= 2u;
    NetEvent* next = static_cast<NetEvent*>(
        glorp_realloc(heap_, static_cast<size_t>(new_cap) * sizeof(NetEvent)));
    if (!next) return false;
    heap_ = next;
    cap_ = new_cap;
    return true;
}

void Network::sift_up(uint32_t idx) {
    while (idx > 0) {
        uint32_t parent = (idx - 1u) >> 1;
        if (!earlier(heap_[idx], heap_[parent])) break;
        NetEvent tmp = heap_[idx];
        heap_[idx] = heap_[parent];
        heap_[parent] = tmp;
        idx = parent;
    }
}

void Network::sift_down(uint32_t idx) {
    while (true) {
        uint32_t left = (idx << 1) + 1u;
        if (left >= size_) break;
        uint32_t smallest = left;
        uint32_t right = left + 1u;
        if (right < size_ && earlier(heap_[right], heap_[left])) {
            smallest = right;
        }
        if (!earlier(heap_[smallest], heap_[idx])) break;
        NetEvent tmp = heap_[idx];
        heap_[idx] = heap_[smallest];
        heap_[smallest] = tmp;
        idx = smallest;
    }
}

void Network::send(uint64_t now, uint32_t from, uint32_t to, const RpcMessage& msg) {
    ++packets_sent_;
    RpcMessage mutable_msg = msg;

    if (from >= num_nodes_ || to >= num_nodes_ || !reach_[from][to]) {
        ++packets_dropped_partition_;
        release_message(mutable_msg);
        return;
    }

    if (cfg_.drop_permille > 0 && rng_.range(1000u) < cfg_.drop_permille) {
        ++packets_dropped_loss_;
        release_message(mutable_msg);
        return;
    }

    uint32_t delay = cfg_.min_delay;
    if (cfg_.max_delay > cfg_.min_delay) {
        delay += rng_.range(cfg_.max_delay - cfg_.min_delay + 1u);
    }
    if (cfg_.reorder_permille > 0 && rng_.range(1000u) < cfg_.reorder_permille) {
        delay += 1u + rng_.range(cfg_.reorder_extra_delay);
    }

    if (!ensure_capacity(size_ + 1u)) {
        release_message(mutable_msg);
        return;
    }

    NetEvent& ev = heap_[size_];
    ev.deliver_tick = now + delay;
    ev.seq_id = next_seq_++;
    ev.from = static_cast<uint8_t>(from);
    ev.to = static_cast<uint8_t>(to);
    ev.msg = mutable_msg;
    sift_up(size_);
    ++size_;
}

bool Network::peek_tick(uint64_t& out_tick) const {
    if (size_ == 0) return false;
    out_tick = heap_[0].deliver_tick;
    return true;
}

bool Network::pop_ready(uint64_t up_to_tick, NetEvent& out) {
    if (size_ == 0 || heap_[0].deliver_tick > up_to_tick) {
        return false;
    }
    out = heap_[0];
    --size_;
    if (size_ > 0) {
        heap_[0] = heap_[size_];
        sift_down(0);
    }
    ++packets_delivered_;
    return true;
}

}  // namespace raft
