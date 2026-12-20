#pragma once
#include <stdint.h>
#include "cfg.hpp"

namespace dom {

class Bitset {
public:
    Bitset() : words_(nullptr), num_words_(0) {}
    explicit Bitset(uint32_t num_bits);
    ~Bitset();

    Bitset(const Bitset &) = delete;
    Bitset &operator=(const Bitset &) = delete;

    void init(uint32_t num_bits);
    void clear_all();
    void set_all(uint32_t num_bits);
    void set(uint32_t bit) { words_[bit >> 6] |= (1ULL << (bit & 63U)); }
    bool test(uint32_t bit) const { return (words_[bit >> 6] & (1ULL << (bit & 63U))) != 0; }

    bool union_from(const Bitset &other);
    bool intersect_from(const Bitset &other);
    bool equals(const Bitset &other) const;

    uint32_t num_words() const { return num_words_; }
    uint64_t word(uint32_t idx) const { return words_[idx]; }

private:
    uint64_t *words_;
    uint32_t num_words_;
};

class DominatorInfo {
public:
    explicit DominatorInfo(const CFG &cfg);
    ~DominatorInfo();

    DominatorInfo(const DominatorInfo &) = delete;
    DominatorInfo &operator=(const DominatorInfo &) = delete;

    void compute();

    // Returns immediate dominator of node u (u itself for entry, UINT32_MAX if unreachable)
    uint32_t idom(uint32_t u) const { return idom_[u]; }

    // O(1) dominance check using Euler tour intervals over the dominator tree
    bool dominates(uint32_t a, uint32_t b) const;

    const Bitset &dominance_frontier(uint32_t u) const { return df_[u]; }

    // Iterated dominance frontier DF+(S) for a seed set of blocks
    void iterated_dominance_frontier(const Bitset &seeds, Bitset &out_idf) const;

    uint32_t tin(uint32_t u) const { return tin_[u]; }
    uint32_t tout(uint32_t u) const { return tout_[u]; }

    // Cross-checks CHK results against O(V^3) dataflow equations + DF definition invariants
    bool self_verify() const;

private:
    const CFG &cfg_;
    uint32_t n_;
    uint32_t *idom_;      // indexed by node ID
    uint32_t *idom_rpo_;  // indexed by RPO index
    Bitset *df_;

    // Dominator tree children (linked list via first_child / next_sib) & Euler tour
    uint32_t *first_child_;
    uint32_t *next_sib_;
    uint32_t *tin_;
    uint32_t *tout_;

    uint32_t intersect_rpo(uint32_t b1_rpo, uint32_t b2_rpo) const;
    void compute_dominance_frontiers();
    void build_dom_tree_euler();
};

} // namespace dom
