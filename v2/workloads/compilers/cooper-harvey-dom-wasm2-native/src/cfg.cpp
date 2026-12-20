#include "cfg.hpp"
#include "glorp_shim.h"

namespace dom {

void CFG::push_edge(EdgeList &list, uint32_t target) {
    // Avoid duplicate multi-edges for clean CFG invariants
    for (uint32_t i = 0; i < list.count; ++i) {
        if (list.data[i] == target) return;
    }
    if (list.count == list.cap) {
        uint32_t new_cap = list.cap == 0 ? 4 : list.cap * 2;
        uint32_t *nd = static_cast<uint32_t *>(glorp_malloc(new_cap * sizeof(uint32_t)));
        for (uint32_t i = 0; i < list.count; ++i) nd[i] = list.data[i];
        if (list.data) glorp_free(list.data);
        list.data = nd;
        list.cap = new_cap;
    }
    list.data[list.count++] = target;
}

CFG::CFG(uint32_t num_nodes, uint32_t entry)
    : n_(num_nodes), entry_(entry), rpo_count_(0) {
    succs_ = static_cast<EdgeList *>(glorp_calloc(n_, sizeof(EdgeList)));
    preds_ = static_cast<EdgeList *>(glorp_calloc(n_, sizeof(EdgeList)));
    node_to_rpo_ = static_cast<uint32_t *>(glorp_malloc(n_ * sizeof(uint32_t)));
    rpo_to_node_ = static_cast<uint32_t *>(glorp_malloc(n_ * sizeof(uint32_t)));
    for (uint32_t i = 0; i < n_; ++i) {
        node_to_rpo_[i] = UINT32_MAX;
        rpo_to_node_[i] = UINT32_MAX;
    }
}

CFG::~CFG() {
    for (uint32_t i = 0; i < n_; ++i) {
        if (succs_[i].data) glorp_free(succs_[i].data);
        if (preds_[i].data) glorp_free(preds_[i].data);
    }
    glorp_free(succs_);
    glorp_free(preds_);
    glorp_free(node_to_rpo_);
    glorp_free(rpo_to_node_);
}

void CFG::add_edge(uint32_t u, uint32_t v) {
    if (u >= n_ || v >= n_) return;
    push_edge(succs_[u], v);
    push_edge(preds_[v], u);
}

void CFG::build_rpo() {
    for (uint32_t i = 0; i < n_; ++i) {
        node_to_rpo_[i] = UINT32_MAX;
    }
    rpo_count_ = 0;
    if (entry_ >= n_) return;

    // Iterative post-order DFS stack
    uint8_t *visited = static_cast<uint8_t *>(glorp_calloc(n_, sizeof(uint8_t)));
    uint32_t *stack_node = static_cast<uint32_t *>(glorp_malloc(n_ * sizeof(uint32_t)));
    uint32_t *stack_edge = static_cast<uint32_t *>(glorp_malloc(n_ * sizeof(uint32_t)));
    uint32_t *postorder = static_cast<uint32_t *>(glorp_malloc(n_ * sizeof(uint32_t)));

    uint32_t sp = 0;
    uint32_t po_cnt = 0;
    visited[entry_] = 1;
    stack_node[sp] = entry_;
    stack_edge[sp] = 0;
    sp++;

    while (sp > 0) {
        uint32_t u = stack_node[sp - 1];
        uint32_t &ei = stack_edge[sp - 1];
        if (ei < succs_[u].count) {
            uint32_t v = succs_[u].data[ei++];
            if (!visited[v]) {
                visited[v] = 1;
                stack_node[sp] = v;
                stack_edge[sp] = 0;
                sp++;
            }
        } else {
            postorder[po_cnt++] = u;
            sp--;
        }
    }

    rpo_count_ = po_cnt;
    for (uint32_t i = 0; i < po_cnt; ++i) {
        uint32_t node = postorder[po_cnt - 1 - i];
        rpo_to_node_[i] = node;
        node_to_rpo_[node] = i;
    }

    glorp_free(visited);
    glorp_free(stack_node);
    glorp_free(stack_edge);
    glorp_free(postorder);
}

CFG *CFG::build_reversed_with_virtual_exit() const {
    uint32_t vexit = n_;
    CFG *rev = new CFG(n_ + 1, vexit);

    for (uint32_t u = 0; u < n_; ++u) {
        if (node_to_rpo_[u] == UINT32_MAX) continue;
        if (succs_[u].count == 0) {
            rev->add_edge(vexit, u);
        }
        for (uint32_t i = 0; i < succs_[u].count; ++i) {
            uint32_t v = succs_[u].data[i];
            rev->add_edge(v, u);
        }
    }
    rev->build_rpo();
    return rev;
}

} // namespace dom
