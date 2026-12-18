#pragma once

#include "ir.hpp"

namespace escape {

static constexpr int32_t kMaxNodes = 256;
static constexpr int32_t kMaxFields = 4;

enum class NodeKind : uint8_t {
    Local = 1,
    Alloc,
    Field,
    GlobalPhantom,
    ArgPhantom,
};

struct CGNode {
    NodeKind kind = NodeKind::Local;
    EscapeState state = EscapeState::NoEscape;
    int32_t inst_idx = -1;
    int32_t field_idx = 0;
    bool aliased = false;
    uint64_t pts_lo = 0; // bitset over Alloc nodes [0..63]
    int32_t field_nodes[kMaxFields]{-1, -1, -1, -1};
};

struct Edge {
    int32_t from;
    int32_t to;
    bool is_deferred;
};

struct EscapeStats {
    int32_t total_allocs = 0;
    int32_t no_escape_stack = 0;
    int32_t scalar_replaced = 0;
    int32_t arg_escape = 0;
    int32_t global_escape = 0;
};

class ConnectionGraph {
public:
    void reset(const Procedure &proc);
    void build(const Procedure &proc);
    void solve_escape();
    EscapeStats promote_and_scalar_replace(Procedure &proc) const;

    int32_t node_count() const { return num_nodes_; }
    const CGNode &node(int32_t id) const { return nodes_[id]; }

private:
    int32_t add_node(NodeKind kind, EscapeState init, int32_t inst_idx, int32_t field_idx);
    void add_deferred(int32_t from, int32_t to);
    int32_t get_or_create_field(int32_t alloc_node, int32_t field_idx);

    CGNode nodes_[kMaxNodes]{};
    int32_t num_nodes_ = 0;
    int32_t var_node_[kMaxVars]{};
    int32_t alloc_nodes_[64]{};
    int32_t num_allocs_ = 0;
    int32_t global_node_ = -1;

    static constexpr int32_t kMaxEdges = 512;
    Edge edges_[kMaxEdges]{};
    int32_t num_edges_ = 0;
};

} // namespace escape
