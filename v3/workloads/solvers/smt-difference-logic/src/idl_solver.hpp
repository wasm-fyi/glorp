#pragma once

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

template <typename T>
class PodVec {
public:
    PodVec() = default;
    void init(size_t initial_cap = 16) {
        data_ = initial_cap ? static_cast<T *>(glorp_malloc(initial_cap * sizeof(T))) : nullptr;
        size_ = 0;
        cap_ = initial_cap;
    }
    void push_back(const T &v) {
        if (size_ == cap_) {
            size_t ncap = cap_ ? cap_ * 2 : 16;
            data_ = static_cast<T *>(glorp_realloc(data_, ncap * sizeof(T)));
            cap_ = ncap;
        }
        data_[size_++] = v;
    }
    void resize(size_t n, const T &fill_val = T{}) {
        if (n > cap_) {
            size_t ncap = cap_ ? cap_ : 16;
            while (ncap < n) ncap *= 2;
            data_ = static_cast<T *>(glorp_realloc(data_, ncap * sizeof(T)));
            cap_ = ncap;
        }
        for (size_t i = size_; i < n; i++) data_[i] = fill_val;
        size_ = n;
    }
    void clear() { size_ = 0; }
    size_t size() const { return size_; }
    bool empty() const { return size_ == 0; }
    T &operator[](size_t i) { return data_[i]; }
    const T &operator[](size_t i) const { return data_[i]; }
    T *data() { return data_; }
    const T *data() const { return data_; }
    T &back() { return data_[size_ - 1]; }
    void pop_back() { if (size_ > 0) size_--; }

private:
    T *data_ = nullptr;
    size_t size_ = 0;
    size_t cap_ = 0;
};

template <typename W>
struct DiffEdge {
    int32_t from;  /* constraint: x_to - x_from <= weight */
    int32_t to;
    W weight;
    int32_t lit_id;
    int32_t prev_out; /* linked-list next edge out of 'from' */
};

template <typename W>
struct PotentialUndo {
    int32_t var;
    W old_pi;
};

struct ScopeFrame {
    size_t edge_mark;
    size_t undo_mark;
};

template <typename W>
class DiffLogicSolver {
public:
    void init(int32_t n_vars);
    void push();
    void pop();

    /* Adds difference constraint: x[to] - x[from] <= weight.
     * Returns true if consistent, false if a negative cycle is detected
     * (in which case conflict_lits holds the minimal negative-cycle witness). */
    bool assert_diff(int32_t to, int32_t from, W weight, int32_t lit_id);

    /* Checks whether all currently active constraints are satisfied by pi[]. */
    bool verify_model() const;

    /* Verifies that conflict_lits[] forms a closed negative-weight cycle. */
    bool verify_conflict_cycle() const;

    /* Checks if x[to] - x[from] <= bound is implied by current potentials / tight path. */
    bool is_tight_equality(int32_t u, int32_t v, W c) const;

    const PodVec<int32_t> &conflict_lits() const { return conflict_lits_; }
    const PodVec<W> &potentials() const { return pi_; }
    int32_t num_vars() const { return n_vars_; }
    size_t num_active_edges() const { return edges_.size(); }
    uint64_t stats_propagations() const { return props_; }
    uint64_t stats_conflicts() const { return conflicts_; }

private:
    int32_t n_vars_ = 0;
    PodVec<W> pi_;
    PodVec<int32_t> head_out_;
    PodVec<DiffEdge<W>> edges_;
    PodVec<PotentialUndo<W>> undo_trail_;
    PodVec<ScopeFrame> scopes_;
    PodVec<int32_t> conflict_lits_;
    PodVec<int32_t> conflict_edges_;

    /* Dijkstra scratch */
    PodVec<W> dist_;
    PodVec<int32_t> parent_edge_;
    PodVec<uint32_t> stamp_;
    PodVec<int32_t> settled_;
    uint32_t cur_stamp_ = 0;

    struct HeapNode {
        W d;
        int32_t v;
    };
    PodVec<HeapNode> heap_;

    uint64_t props_ = 0;
    uint64_t conflicts_ = 0;

    void heap_push(W d, int32_t v);
    HeapNode heap_pop();
};

/* DPLL(T)-style incremental branching driver using tail-call recursion */
struct DiffClause {
    int32_t a_to, a_from;
    int64_t a_w;
    int32_t b_to, b_from;
    int64_t b_w;
};

struct SmtDisjResult {
    bool sat;
    uint32_t decisions;
    uint32_t conflicts;
    uint64_t model_hash;
};

SmtDisjResult solve_disjunctive_idl(int32_t n_vars, const DiffEdge<int64_t> *unit_edges, size_t n_units,
                                    const DiffClause *clauses, size_t n_clauses);
