#pragma once
#include <stdint.h>
#include <stddef.h>

namespace dom {

struct EdgeList {
    uint32_t *data;
    uint32_t count;
    uint32_t cap;
};

class CFG {
public:
    explicit CFG(uint32_t num_nodes, uint32_t entry = 0);
    ~CFG();

    CFG(const CFG &) = delete;
    CFG &operator=(const CFG &) = delete;

    void add_edge(uint32_t u, uint32_t v);
    void build_rpo();

    uint32_t num_nodes() const { return n_; }
    uint32_t entry() const { return entry_; }
    uint32_t reachable_count() const { return rpo_count_; }

    const uint32_t *succ_begin(uint32_t u) const { return succs_[u].data; }
    uint32_t succ_count(uint32_t u) const { return succs_[u].count; }

    const uint32_t *pred_begin(uint32_t u) const { return preds_[u].data; }
    uint32_t pred_count(uint32_t u) const { return preds_[u].count; }

    // RPO index in [0, rpo_count_) for reachable nodes, or UINT32_MAX if unreachable
    uint32_t rpo_of(uint32_t u) const { return node_to_rpo_[u]; }
    uint32_t node_at_rpo(uint32_t r) const { return rpo_to_node_[r]; }

    // Builds reversed CFG with a single virtual exit node (id = n_) connected to all sink/exit nodes
    CFG *build_reversed_with_virtual_exit() const;

private:
    uint32_t n_;
    uint32_t entry_;
    EdgeList *succs_;
    EdgeList *preds_;
    uint32_t *node_to_rpo_;
    uint32_t *rpo_to_node_;
    uint32_t rpo_count_;

    static void push_edge(EdgeList &list, uint32_t target);
};

} // namespace dom
