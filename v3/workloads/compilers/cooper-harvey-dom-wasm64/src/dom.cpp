#include "dom.hpp"
#include "glorp_shim.h"

namespace dom {

Bitset::Bitset(uint32_t num_bits) : words_(nullptr), num_words_(0) {
    init(num_bits);
}

Bitset::~Bitset() {
    if (words_) glorp_free(words_);
}

void Bitset::init(uint32_t num_bits) {
    if (words_) glorp_free(words_);
    num_words_ = (num_bits + 63U) >> 6;
    if (num_words_ == 0) num_words_ = 1;
    words_ = static_cast<uint64_t *>(glorp_calloc(num_words_, sizeof(uint64_t)));
}

void Bitset::clear_all() {
    for (uint32_t i = 0; i < num_words_; ++i) words_[i] = 0;
}

void Bitset::set_all(uint32_t num_bits) {
    clear_all();
    uint32_t full = num_bits >> 6;
    for (uint32_t i = 0; i < full; ++i) words_[i] = ~0ULL;
    uint32_t rem = num_bits & 63U;
    if (rem > 0) words_[full] = (1ULL << rem) - 1ULL;
}

bool Bitset::union_from(const Bitset &other) {
    bool changed = false;
    for (uint32_t i = 0; i < num_words_; ++i) {
        uint64_t prev = words_[i];
        uint64_t next = prev | other.words_[i];
        if (next != prev) {
            words_[i] = next;
            changed = true;
        }
    }
    return changed;
}

bool Bitset::intersect_from(const Bitset &other) {
    bool changed = false;
    for (uint32_t i = 0; i < num_words_; ++i) {
        uint64_t prev = words_[i];
        uint64_t next = prev & other.words_[i];
        if (next != prev) {
            words_[i] = next;
            changed = true;
        }
    }
    return changed;
}

bool Bitset::equals(const Bitset &other) const {
    for (uint32_t i = 0; i < num_words_; ++i) {
        if (words_[i] != other.words_[i]) return false;
    }
    return true;
}

DominatorInfo::DominatorInfo(const CFG &cfg) : cfg_(cfg), n_(cfg.num_nodes()) {
    idom_ = static_cast<uint32_t *>(glorp_malloc(n_ * sizeof(uint32_t)));
    idom_rpo_ = static_cast<uint32_t *>(glorp_malloc(n_ * sizeof(uint32_t)));
    df_ = new Bitset[n_];
    for (uint32_t i = 0; i < n_; ++i) {
        idom_[i] = UINT32_MAX;
        idom_rpo_[i] = UINT32_MAX;
        df_[i].init(n_);
    }
    first_child_ = static_cast<uint32_t *>(glorp_malloc(n_ * sizeof(uint32_t)));
    next_sib_ = static_cast<uint32_t *>(glorp_malloc(n_ * sizeof(uint32_t)));
    tin_ = static_cast<uint32_t *>(glorp_malloc(n_ * sizeof(uint32_t)));
    tout_ = static_cast<uint32_t *>(glorp_malloc(n_ * sizeof(uint32_t)));
    for (uint32_t i = 0; i < n_; ++i) {
        first_child_[i] = UINT32_MAX;
        next_sib_[i] = UINT32_MAX;
        tin_[i] = 0;
        tout_[i] = 0;
    }
}

DominatorInfo::~DominatorInfo() {
    glorp_free(idom_);
    glorp_free(idom_rpo_);
    delete[] df_;
    glorp_free(first_child_);
    glorp_free(next_sib_);
    glorp_free(tin_);
    glorp_free(tout_);
}

uint32_t DominatorInfo::intersect_rpo(uint32_t b1_rpo, uint32_t b2_rpo) const {
    uint32_t f1 = b1_rpo;
    uint32_t f2 = b2_rpo;
    while (f1 != f2) {
        while (f1 > f2) {
            f1 = idom_rpo_[f1];
        }
        while (f2 > f1) {
            f2 = idom_rpo_[f2];
        }
    }
    return f1;
}

void DominatorInfo::compute() {
    uint32_t rcount = cfg_.reachable_count();
    if (rcount == 0) return;

    // Entry is always at RPO index 0
    idom_rpo_[0] = 0;

    bool changed = true;
    while (changed) {
        changed = false;
        for (uint32_t r = 1; r < rcount; ++r) {
            uint32_t b = cfg_.node_at_rpo(r);
            const uint32_t *preds = cfg_.pred_begin(b);
            uint32_t pcnt = cfg_.pred_count(b);

            uint32_t new_idom_rpo = UINT32_MAX;
            for (uint32_t i = 0; i < pcnt; ++i) {
                uint32_t p_rpo = cfg_.rpo_of(preds[i]);
                if (p_rpo == UINT32_MAX || idom_rpo_[p_rpo] == UINT32_MAX) continue;
                if (new_idom_rpo == UINT32_MAX) {
                    new_idom_rpo = p_rpo;
                } else {
                    new_idom_rpo = intersect_rpo(p_rpo, new_idom_rpo);
                }
            }

            if (new_idom_rpo != UINT32_MAX && idom_rpo_[r] != new_idom_rpo) {
                idom_rpo_[r] = new_idom_rpo;
                changed = true;
            }
        }
    }

    for (uint32_t r = 0; r < rcount; ++r) {
        uint32_t node = cfg_.node_at_rpo(r);
        uint32_t dom_node = cfg_.node_at_rpo(idom_rpo_[r]);
        idom_[node] = dom_node;
    }

    compute_dominance_frontiers();
    build_dom_tree_euler();
}

void DominatorInfo::compute_dominance_frontiers() {
    uint32_t rcount = cfg_.reachable_count();
    for (uint32_t r = 0; r < rcount; ++r) {
        uint32_t b = cfg_.node_at_rpo(r);
        const uint32_t *preds = cfg_.pred_begin(b);
        uint32_t pcnt = cfg_.pred_count(b);

        // Count reachable predecessors
        uint32_t reach_preds = 0;
        for (uint32_t i = 0; i < pcnt; ++i) {
            if (cfg_.rpo_of(preds[i]) != UINT32_MAX) reach_preds++;
        }
        if (reach_preds < 2) continue;

        uint32_t b_idom = idom_[b];
        for (uint32_t i = 0; i < pcnt; ++i) {
            uint32_t p = preds[i];
            if (cfg_.rpo_of(p) == UINT32_MAX) continue;
            uint32_t runner = p;
            while (runner != b_idom && runner != UINT32_MAX) {
                df_[runner].set(b);
                if (runner == idom_[runner]) break;
                runner = idom_[runner];
            }
        }
    }
}

void DominatorInfo::build_dom_tree_euler() {
    uint32_t rcount = cfg_.reachable_count();
    if (rcount == 0) return;

    // Insert children in reverse RPO so sibling order is deterministic RPO order
    for (uint32_t r = rcount; r > 1; --r) {
        uint32_t u = cfg_.node_at_rpo(r - 1);
        uint32_t p = idom_[u];
        if (p != UINT32_MAX && p != u) {
            next_sib_[u] = first_child_[p];
            first_child_[p] = u;
        }
    }

    uint32_t *stk_node = static_cast<uint32_t *>(glorp_malloc(rcount * sizeof(uint32_t)));
    uint32_t *stk_child = static_cast<uint32_t *>(glorp_malloc(rcount * sizeof(uint32_t)));

    uint32_t entry = cfg_.entry();
    uint32_t sp = 0;
    uint32_t timer = 1;

    stk_node[sp] = entry;
    stk_child[sp] = first_child_[entry];
    tin_[entry] = timer++;
    sp++;

    while (sp > 0) {
        uint32_t &ch = stk_child[sp - 1];
        if (ch != UINT32_MAX) {
            uint32_t child = ch;
            ch = next_sib_[child];
            stk_node[sp] = child;
            stk_child[sp] = first_child_[child];
            tin_[child] = timer++;
            sp++;
        } else {
            uint32_t u = stk_node[sp - 1];
            tout_[u] = timer++;
            sp--;
        }
    }

    glorp_free(stk_node);
    glorp_free(stk_child);
}

bool DominatorInfo::dominates(uint32_t a, uint32_t b) const {
    if (tin_[a] == 0 || tin_[b] == 0) return false;
    return tin_[a] <= tin_[b] && tout_[b] <= tout_[a];
}

void DominatorInfo::iterated_dominance_frontier(const Bitset &seeds, Bitset &out_idf) const {
    out_idf.clear_all();
    Bitset work(n_);
    Bitset visited(n_);
    work.union_from(seeds);
    visited.union_from(seeds);

    uint32_t *queue = static_cast<uint32_t *>(glorp_malloc(n_ * sizeof(uint32_t)));
    uint32_t head = 0, tail = 0;
    for (uint32_t u = 0; u < n_; ++u) {
        if (seeds.test(u)) queue[tail++] = u;
    }

    while (head < tail) {
        uint32_t x = queue[head++];
        const Bitset &dfx = df_[x];
        for (uint32_t y = 0; y < n_; ++y) {
            if (dfx.test(y)) {
                out_idf.set(y);
                if (!visited.test(y)) {
                    visited.set(y);
                    queue[tail++] = y;
                }
            }
        }
    }
    glorp_free(queue);
}

bool DominatorInfo::self_verify() const {
    uint32_t rcount = cfg_.reachable_count();
    if (rcount == 0) return true;

    // 1. Naive iterative dataflow solver: Dom(entry) = {entry}, Dom(u) = {u} U inter_p Dom(p)
    Bitset *dom_sets = new Bitset[n_];
    for (uint32_t i = 0; i < n_; ++i) {
        dom_sets[i].init(n_);
        if (cfg_.rpo_of(i) != UINT32_MAX) {
            if (i == cfg_.entry()) {
                dom_sets[i].set(i);
            } else {
                dom_sets[i].set_all(n_);
            }
        }
    }

    Bitset tmp(n_);
    bool changed = true;
    while (changed) {
        changed = false;
        for (uint32_t r = 1; r < rcount; ++r) {
            uint32_t u = cfg_.node_at_rpo(r);
            const uint32_t *preds = cfg_.pred_begin(u);
            uint32_t pcnt = cfg_.pred_count(u);

            bool first = true;
            for (uint32_t i = 0; i < pcnt; ++i) {
                uint32_t p = preds[i];
                if (cfg_.rpo_of(p) == UINT32_MAX) continue;
                if (first) {
                    tmp.clear_all();
                    tmp.union_from(dom_sets[p]);
                    first = false;
                } else {
                    tmp.intersect_from(dom_sets[p]);
                }
            }
            tmp.set(u);
            if (!tmp.equals(dom_sets[u])) {
                dom_sets[u].clear_all();
                dom_sets[u].union_from(tmp);
                changed = true;
            }
        }
    }

    bool ok = true;
    for (uint32_t r = 0; r < rcount && ok; ++r) {
        uint32_t b = cfg_.node_at_rpo(r);
        for (uint32_t s = 0; s < rcount; ++s) {
            uint32_t a = cfg_.node_at_rpo(s);
            if (dominates(a, b) != dom_sets[b].test(a)) {
                ok = false;
                break;
            }
        }
    }

    // 2. Verify Dominance Frontier invariant:
    // y in DF[x] iff exists p in pred(y) (reachable) s.t. dominates(x, p) && !(dominates(x, y) && x != y)
    for (uint32_t rx = 0; rx < rcount && ok; ++rx) {
        uint32_t x = cfg_.node_at_rpo(rx);
        for (uint32_t ry = 0; ry < rcount; ++ry) {
            uint32_t y = cfg_.node_at_rpo(ry);
            bool expected_in_df = false;
            const uint32_t *preds = cfg_.pred_begin(y);
            uint32_t pcnt = cfg_.pred_count(y);
            for (uint32_t i = 0; i < pcnt; ++i) {
                uint32_t p = preds[i];
                if (cfg_.rpo_of(p) == UINT32_MAX) continue;
                if (dominates(x, p) && !(dominates(x, y) && x != y)) {
                    expected_in_df = true;
                    break;
                }
            }
            if (df_[x].test(y) != expected_in_df) {
                ok = false;
                break;
            }
        }
    }

    delete[] dom_sets;
    return ok;
}

} // namespace dom
