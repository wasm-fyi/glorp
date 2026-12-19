#pragma once
#include <stdint.h>
#include "types.hpp"
#include "vec.hpp"
#include "arena.hpp"
#include "heap.hpp"

namespace sat {

class CdclSolver {
public:
    CdclSolver();
    ~CdclSolver();

    void reset(uint32_t num_vars);
    Var new_var(bool default_polarity = false);
    bool add_clause(const Lit* lits, uint32_t len);
    bool add_clause(const Vec<Lit>& lits) { return add_clause(lits.data(), lits.size()); }

    Status solve(uint64_t conflict_budget = 250000u);

    uint32_t num_vars() const { return num_vars_; }
    LBool model_value(Var v) const { return model_[static_cast<uint32_t>(v)]; }
    const Vec<LBool>& model() const { return model_; }
    const SolverStats& stats() const { return stats_; }

    // Verifies that `model_` satisfies all original clauses in `clauses_`.
    bool verify_model(const Vec<Vec<Lit>>& orig_cnf) const;

    // Computes XXH64 fingerprint of model (or UNSAT proof summary).
    uint64_t digest_result(Status st) const;

private:
    // Tail-call CDCL state machine steps (compiled to Wasm 3.0 return_call via musttail)
    struct SearchCtx {
        CdclSolver* solver;
        uint64_t conflict_budget;
        uint64_t conflicts_since_restart;
        uint64_t restart_limit;
        uint32_t restart_idx;
        CRef confl;
    };

    static Status step_propagate(SearchCtx* ctx);
    static Status step_conflict(SearchCtx* ctx);
    static Status step_decide(SearchCtx* ctx);
    static Status step_restart(SearchCtx* ctx);

    inline LBool value(Var v) const { return assigns_[static_cast<uint32_t>(v)]; }
    inline LBool value(Lit p) const { return lbool_xor(assigns_[static_cast<uint32_t>(p.var())], p.sign()); }
    inline uint32_t decision_level() const { return trail_lim_.size(); }

    void attach_clause(CRef cr);
    void detach_clause(CRef cr);
    void unchecked_enqueue(Lit p, CRef from = kCRefUndef);
    void cancel_until(uint32_t level);

    CRef propagate();
    int32_t find_non_false_simd(const Lit* lits, uint32_t start, uint32_t end) const;

    void analyze(CRef confl, Vec<Lit>& out_learnt, uint32_t& out_btlevel, uint32_t& out_lbd);
    bool lit_redundant(Lit p, uint32_t abstract_levels);
    uint32_t compute_lbd(const Vec<Lit>& lits);

    void var_bump_activity(Var v, float mult = 1.0f);
    void var_decay_activity();
    void clause_bump_activity(Clause& c);
    void clause_decay_activity();

    Lit pick_branch_lit();
    void reduce_db();
    void garbage_collect();
    void check_garbage();

    static uint64_t luby(uint32_t x);

    // Core solver state
    bool ok_;
    uint32_t num_vars_;
    ClauseArena ca_;

    Vec<CRef> clauses_;
    Vec<CRef> learnts_;

    // 2-watched literal lists indexed by Lit::idx()
    Vec<Vec<Watcher>> watches_;
    // Compact binary clause implication lists (blocker-free fast BCP)
    Vec<Vec<Lit>> bin_watches_;

    // Implication graph & assignment trail
    Vec<LBool> assigns_;
    Vec<uint8_t> polarity_;   // phase saving
    Vec<CRef> reason_;
    Vec<uint32_t> level_;
    Vec<Lit> trail_;
    Vec<uint32_t> trail_lim_;
    uint32_t qhead_;

    // EVSIDS activities & heap
    Vec<float> activity_;
    float var_inc_;
    float var_decay_;
    float clause_inc_;
    float clause_decay_;
    EvsidsHeap order_heap_;

    // Conflict analysis scratch buffers
    Vec<uint8_t> seen_;
    Vec<uint32_t> lbd_stamp_;
    uint32_t lbd_token_;
    Vec<Lit> analyze_stack_;
    Vec<Lit> analyze_toclear_;
    Vec<Lit> learnt_clause_;
    Vec<Lit> add_tmp_;

    // Learned DB management
    uint32_t max_learnts_;
    uint32_t learnt_inc_;
    uint32_t restart_first_;

    // Final model & stats
    Vec<LBool> model_;
    SolverStats stats_;
};

} // namespace sat
