#ifndef LCG_SOLVER_HPP
#define LCG_SOLVER_HPP

#include "containers.hpp"
#include "int_var.hpp"
#include "sat_types.hpp"

namespace lcg {

class Propagator {
public:
    uint16_t id = 0;
    bool in_queue = false;
    virtual ~Propagator() = default;

    /* Run finite-domain propagation. Returns false if a conflict occurred (conflict_lits populated). */
    virtual bool propagate(LcgSolver &s) = 0;

    /* Lazily materialize explanation clause for `implied` (or conflict if implied == LIT_FALSE)
     * given `reason` and trail cutoff `pos_limit` (all antecedent literals MUST have trail_pos < pos_limit).
     * `out_clause` must have `implied` as element 0 (when implied != LIT_FALSE) and all other literals FALSE.
     */
    virtual void explain(LcgSolver &s, Lit implied, const Reason &reason,
                         uint32_t pos_limit, Vec<Lit> &out_clause) = 0;
};

struct SolverStats {
    uint64_t conflicts = 0;
    uint64_t decisions = 0;
    uint64_t propagations = 0;
    uint64_t lazy_explanations = 0;
    uint64_t learned_clauses = 0;
    uint64_t restarts = 0;
    uint64_t prop_calls = 0;
};

class LcgSolver {
public:
    LcgSolver();
    ~LcgSolver();

    /* Variable & clause construction */
    Var new_bool_var(bool decision_var = true);
    uint16_t new_int_var(int32_t min_val, int32_t max_val, bool direct_encode = false);
    void ensure_direct_encoded(uint16_t iv);

    bool add_clause(const Vec<Lit> &lits);
    bool add_unit(Lit p);
    bool add_binary(Lit p, Lit q);
    bool add_ternary(Lit p, Lit q, Lit r);

    uint16_t add_propagator(Propagator *prop);
    void subscribe_bounds(uint16_t iv, uint16_t prop_id);
    void subscribe_holes(uint16_t iv, uint16_t prop_id);
    void enqueue_propagator(uint16_t prop_id);

    /* Literal queries */
    inline LBool value(Var v) const { return assigns_[v]; }
    inline LBool value(Lit p) const {
        LBool lv = assigns_[p.var()];
        if (lv == LBool::Undef) return LBool::Undef;
        if (!p.sign()) return lv;
        return lv == LBool::True ? LBool::False : LBool::True;
    }
    inline bool is_true(Lit p) const { return value(p) == LBool::True; }
    inline bool is_false(Lit p) const { return value(p) == LBool::False; }
    inline bool is_undef(Lit p) const { return value(p) == LBool::Undef; }
    inline uint32_t level(Var v) const { return level_[v]; }
    inline uint32_t trail_pos(Var v) const { return trail_pos_[v]; }
    inline uint32_t current_trail_size() const { return trail_.size(); }
    inline uint32_t decision_level() const { return trail_lim_.size(); }

    /* Integer variable queries */
    inline const IntVarData &ivar(uint16_t id) const { return int_vars_[id]; }
    inline IntVarData &ivar(uint16_t id) { return int_vars_[id]; }
    inline int32_t lb(uint16_t id) const { return int_vars_[id].lb; }
    inline int32_t ub(uint16_t id) const { return int_vars_[id].ub; }
    inline int32_t val(uint16_t id) const { return int_vars_[id].lb; }
    inline bool is_fixed(uint16_t id) const { return int_vars_[id].lb == int_vars_[id].ub; }
    inline Lit ge_lit(uint16_t id, int32_t v) const { return int_vars_[id].ge_lit(v); }
    inline Lit le_lit(uint16_t id, int32_t v) const { return int_vars_[id].le_lit(v); }
    inline Lit eq_lit(uint16_t id, int32_t v) const { return int_vars_[id].eq_lit(v); }

    /* Time-travel bound queries strictly before `pos_limit` on the SAT trail (guarantees acyclic explanations!) */
    int32_t lb_before(uint16_t id, uint32_t pos_limit) const;
    int32_t ub_before(uint16_t id, uint32_t pos_limit) const;
    bool lit_true_before(Lit p, uint32_t pos_limit) const;

    /* Propagator interface for setting integer bounds or arbitrary literals with lazy reasons */
    bool enqueue_lit(Lit p, Reason r);
    bool set_lb(uint16_t iv, int32_t new_lb, Reason r);
    bool set_ub(uint16_t iv, int32_t new_ub, Reason r);
    bool remove_val(uint16_t iv, int32_t v, Reason r);
    void trigger_conflict(const Vec<Lit> &conflict_clause);

    /* Solving (supports incremental bound tightening while preserving all learned nogoods!) */
    bool solve(uint64_t conflict_budget = 200000u);
    void cancel_to_root() { backtrack(0); }

    inline const SolverStats &stats() const { return stats_; }
    inline uint32_t num_int_vars() const { return int_vars_.size(); }

private:
    bool ok_;
    SolverStats stats_;

    /* SAT state */
    Vec<LBool> assigns_;
    Vec<uint32_t> level_;
    Vec<uint32_t> trail_pos_;
    Vec<Reason> reason_;
    Vec<uint8_t> polarity_;
    Vec<uint8_t> decision_var_;
    Vec<float> activity_;
    float var_inc_;
    float clause_inc_;

    Vec<Lit> trail_;
    Vec<uint32_t> trail_lim_;
    uint32_t qhead_;

    /* Clauses and 2-Watched-Literals */
    Vec<Clause> clauses_;
    Vec<Lit> lit_pool_;
    Vec<Vec<Watch>> watches_;
    Vec<ClauseRef> learned_refs_;
    uint32_t learned_limit_;

    /* Literal -> IntVar hooks */
    Vec<LitHook> lit_hooks_;

    /* IntVars & undo trail */
    Vec<IntVarData> int_vars_;
    Vec<BoundUndo> bound_trail_;
    Vec<uint32_t> bound_trail_lim_;

    /* Propagators & FIFO propagation queue */
    Vec<Propagator *> props_;
    Vec<uint16_t> prop_queue_;
    uint32_t prop_qhead_;

    /* Conflict & 1-UIP analysis scratch */
    bool has_cp_conflict_;
    Vec<Lit> conflict_lits_;
    Vec<uint8_t> seen_;
    Vec<uint32_t> lbd_stamp_;
    uint32_t lbd_counter_;
    Vec<Lit> explain_buf_;
    Vec<Lit> analyze_stack_;

    /* VSIDS binary max-heap over Bool Vars */
    Vec<Var> heap_;
    Vec<int32_t> heap_pos_;

    void heap_sift_up(uint32_t idx);
    void heap_sift_down(uint32_t idx);
    void heap_insert(Var v);
    Var heap_pop_max();
    void bump_var_activity(Var v);
    void rescale_var_activities_simd();
    void bump_clause_activity(ClauseRef cr);
    void rescale_clause_activities();

    ClauseRef alloc_clause(const Vec<Lit> &lits, bool learned, uint32_t lbd);
    void attach_clause(ClauseRef cr);
    void detach_watch(Lit p, ClauseRef cr);
    bool unchecked_enqueue(Lit p, Reason r);
    bool propagate_sat();
    bool propagate_all();

    void backtrack(uint32_t target_level);
    void analyze_conflict(Vec<Lit> &out_learnt, uint32_t &out_bt_level, uint32_t &out_lbd);
    bool lit_redundant(Lit p);
    uint32_t compute_lbd(const Vec<Lit> &lits);
    void reduce_learned_db();
    Lit pick_branch_lit();

    static uint32_t luby(uint32_t i);
};

} // namespace lcg

#endif /* LCG_SOLVER_HPP */
