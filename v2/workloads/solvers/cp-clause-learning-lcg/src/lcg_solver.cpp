#include "lcg_solver.hpp"
#include <wasm_simd128.h>

namespace lcg {

LcgSolver::LcgSolver()
    : ok_(true),
      var_inc_(1.0f),
      clause_inc_(1.0f),
      qhead_(0),
      learned_limit_(512u),
      prop_qhead_(0),
      has_cp_conflict_(false),
      lbd_counter_(1u) {
    /* Var 0 = constant TRUE literal, permanently assigned at decision level 0 */
    Var v0 = new_bool_var(false);
    (void)v0;
    assigns_[0] = LBool::True;
    level_[0] = 0;
    trail_pos_[0] = 0;
    reason_[0] = Reason::decision();
    trail_.push(LIT_TRUE);
    qhead_ = 1u;
}

LcgSolver::~LcgSolver() {
    for (uint32_t i = 0; i < props_.size(); i++) {
        delete props_[i];
    }
}

Var LcgSolver::new_bool_var(bool decision_var) {
    Var v = assigns_.size();
    assigns_.push(LBool::Undef);
    level_.push(0);
    trail_pos_.push(0);
    reason_.push(Reason::decision());
    polarity_.push(0); /* default false = prefer smaller bounds / earlier start times */
    decision_var_.push(decision_var ? 1u : 0u);
    activity_.push(0.0f);
    seen_.push(0);
    lbd_stamp_.push(0);
    heap_pos_.push(-1);

    /* Two watch lists and two LitHooks per variable (pos & neg literal) */
    watches_.push(Vec<Watch>());
    watches_.push(Vec<Watch>());
    lit_hooks_.push(LitHook{0, LitHookKind::None, 0});
    lit_hooks_.push(LitHook{0, LitHookKind::None, 0});

    if (decision_var) {
        heap_insert(v);
    }
    return v;
}

uint16_t LcgSolver::new_int_var(int32_t min_val, int32_t max_val, bool direct_encode) {
    uint16_t id = static_cast<uint16_t>(int_vars_.size());
    int_vars_.push(IntVarData());
    IntVarData &iv = int_vars_[id];
    iv.min_val = min_val;
    iv.max_val = max_val;
    iv.lb = min_val;
    iv.ub = max_val;
    iv.direct_encoded = false;

    if (max_val > min_val) {
        uint32_t span = static_cast<uint32_t>(max_val - min_val);
        iv.ge_vars.reserve(span);
        for (int32_t v = min_val + 1; v <= max_val; v++) {
            Var bv = new_bool_var(true);
            iv.ge_vars.push(bv);
            Lit pos = Lit(bv, false); /* [x >= v] */
            Lit neg = Lit(bv, true);  /* [x <= v - 1] */
            lit_hooks_[pos.x] = LitHook{id, LitHookKind::IntGe, v};
            lit_hooks_[neg.x] = LitHook{id, LitHookKind::IntLe, v - 1};
        }
        /* Order-encoding monotonicity axioms: [x >= v + 1] -> [x >= v] */
        for (int32_t v = min_val + 1; v < max_val; v++) {
            Lit ge_hi = iv.ge_lit(v + 1);
            Lit ge_lo = iv.ge_lit(v);
            add_binary(~ge_hi, ge_lo);
        }
    }

    if (direct_encode) {
        ensure_direct_encoded(id);
    }
    return id;
}

void LcgSolver::ensure_direct_encoded(uint16_t id) {
    IntVarData &iv = int_vars_[id];
    if (iv.direct_encoded || iv.min_val == iv.max_val) {
        iv.direct_encoded = true;
        return;
    }
    uint32_t span = static_cast<uint32_t>(iv.max_val - iv.min_val + 1);
    iv.eq_vars.resize(span, VAR_UNDEF);
    for (int32_t v = iv.min_val; v <= iv.max_val; v++) {
        uint32_t idx = static_cast<uint32_t>(v - iv.min_val);
        if (v == iv.min_val) {
            iv.eq_vars[idx] = iv.le_lit(v).var();
            continue;
        }
        if (v == iv.max_val) {
            iv.eq_vars[idx] = iv.ge_lit(v).var();
            continue;
        }
        Var ev = new_bool_var(false);
        iv.eq_vars[idx] = ev;
        Lit eq = Lit(ev, false);
        Lit ne = Lit(ev, true);
        lit_hooks_[eq.x] = LitHook{id, LitHookKind::IntEq, v};
        lit_hooks_[ne.x] = LitHook{id, LitHookKind::IntNe, v};

        Lit ge = iv.ge_lit(v);
        Lit le = iv.le_lit(v);
        /* [x == v] <-> ([x >= v] /\ [x <= v]) */
        add_binary(~eq, ge);
        add_binary(~eq, le);
        add_ternary(eq, ~ge, ~le);
    }
    iv.direct_encoded = true;
}

uint16_t LcgSolver::add_propagator(Propagator *prop) {
    uint16_t pid = static_cast<uint16_t>(props_.size());
    prop->id = pid;
    prop->in_queue = false;
    props_.push(prop);
    enqueue_propagator(pid);
    return pid;
}

void LcgSolver::subscribe_bounds(uint16_t iv, uint16_t prop_id) {
    Vec<uint16_t> &list = int_vars_[iv].bound_props;
    for (uint32_t i = 0; i < list.size(); i++) {
        if (list[i] == prop_id) return;
    }
    list.push(prop_id);
}

void LcgSolver::subscribe_holes(uint16_t iv, uint16_t prop_id) {
    Vec<uint16_t> &list = int_vars_[iv].hole_props;
    for (uint32_t i = 0; i < list.size(); i++) {
        if (list[i] == prop_id) return;
    }
    list.push(prop_id);
}

void LcgSolver::enqueue_propagator(uint16_t prop_id) {
    if (!props_[prop_id]->in_queue) {
        props_[prop_id]->in_queue = true;
        prop_queue_.push(prop_id);
    }
}

/* -------------------------------------------------------------------------
 * Clause Database & 2-Watched-Literals
 * ------------------------------------------------------------------------- */

ClauseRef LcgSolver::alloc_clause(const Vec<Lit> &lits, bool learned, uint32_t lbd) {
    ClauseRef cr = clauses_.size();
    Clause c;
    c.size = lits.size();
    c.lbd = lbd;
    c.activity = 0.0f;
    c.learned = learned ? 1u : 0u;
    c.deleted = 0u;
    c.pad = 0u;
    c.lits_offset = lit_pool_.size();
    clauses_.push(c);
    for (uint32_t i = 0; i < lits.size(); i++) {
        lit_pool_.push(lits[i]);
    }
    return cr;
}

void LcgSolver::attach_clause(ClauseRef cr) {
    const Clause &c = clauses_[cr];
    Lit l0 = lit_pool_[c.lits_offset];
    Lit l1 = lit_pool_[c.lits_offset + 1u];
    if (c.size == 2u) {
        watches_[(~l0).x].push(Watch{cr, l1, true});
        watches_[(~l1).x].push(Watch{cr, l0, true});
    } else {
        watches_[(~l0).x].push(Watch{cr, l1, false});
        watches_[(~l1).x].push(Watch{cr, l0, false});
    }
}

void LcgSolver::detach_watch(Lit p, ClauseRef cr) {
    Vec<Watch> &ws = watches_[p.x];
    for (uint32_t i = 0; i < ws.size(); i++) {
        if (ws[i].cr == cr) {
            ws[i] = ws.back();
            ws.pop();
            return;
        }
    }
}

bool LcgSolver::add_clause(const Vec<Lit> &raw) {
    if (!ok_) return false;
    Vec<Lit> lits;
    lits.reserve(raw.size());
    for (uint32_t i = 0; i < raw.size(); i++) {
        Lit p = raw[i];
        if (value(p) == LBool::True) return true;
        if (value(p) == LBool::False) continue;
        bool dup = false;
        for (uint32_t j = 0; j < lits.size(); j++) {
            if (lits[j] == p) { dup = true; break; }
            if (lits[j] == ~p) return true; /* tautology */
        }
        if (!dup) lits.push(p);
    }
    if (lits.empty()) {
        ok_ = false;
        return false;
    }
    if (lits.size() == 1u) {
        if (!unchecked_enqueue(lits[0], Reason::decision())) {
            ok_ = false;
            return false;
        }
        return true;
    }
    ClauseRef cr = alloc_clause(lits, false, 0);
    attach_clause(cr);
    return true;
}

bool LcgSolver::add_unit(Lit p) {
    Vec<Lit> c;
    c.push(p);
    return add_clause(c);
}

bool LcgSolver::add_binary(Lit p, Lit q) {
    Vec<Lit> c;
    c.push(p);
    c.push(q);
    return add_clause(c);
}

bool LcgSolver::add_ternary(Lit p, Lit q, Lit r) {
    Vec<Lit> c;
    c.push(p);
    c.push(q);
    c.push(r);
    return add_clause(c);
}

/* -------------------------------------------------------------------------
 * Trail, Bounds Channeling, and Time-Travel Queries
 * ------------------------------------------------------------------------- */

bool LcgSolver::unchecked_enqueue(Lit p, Reason r) {
    LBool cur = value(p);
    if (cur == LBool::True) return true;
    if (cur == LBool::False) return false;

    Var v = p.var();
    assigns_[v] = p.sign() ? LBool::False : LBool::True;
    level_[v] = decision_level();
    trail_pos_[v] = trail_.size();
    reason_[v] = r;
    polarity_[v] = p.sign() ? 1u : 0u;
    trail_.push(p);

    /* Channel SAT assignment into IntVar bounds and wake subscribed CP propagators */
    const LitHook &hk = lit_hooks_[p.x];
    if (hk.kind == LitHookKind::IntGe) {
        IntVarData &iv = int_vars_[hk.int_var];
        if (hk.val > iv.lb) {
            bound_trail_.push(BoundUndo{hk.int_var, 1u, iv.lb});
            iv.lb = hk.val;
            for (uint32_t i = 0; i < iv.bound_props.size(); i++) {
                enqueue_propagator(iv.bound_props[i]);
            }
        }
    } else if (hk.kind == LitHookKind::IntLe) {
        IntVarData &iv = int_vars_[hk.int_var];
        if (hk.val < iv.ub) {
            bound_trail_.push(BoundUndo{hk.int_var, 0u, iv.ub});
            iv.ub = hk.val;
            for (uint32_t i = 0; i < iv.bound_props.size(); i++) {
                enqueue_propagator(iv.bound_props[i]);
            }
        }
    } else if (hk.kind == LitHookKind::IntNe || hk.kind == LitHookKind::IntEq) {
        IntVarData &iv = int_vars_[hk.int_var];
        for (uint32_t i = 0; i < iv.hole_props.size(); i++) {
            enqueue_propagator(iv.hole_props[i]);
        }
    }
    return true;
}

bool LcgSolver::lit_true_before(Lit p, uint32_t pos_limit) const {
    if (p == LIT_TRUE) return true;
    if (p == LIT_FALSE) return false;
    return is_true(p) && trail_pos_[p.var()] < pos_limit;
}

int32_t LcgSolver::lb_before(uint16_t id, uint32_t pos_limit) const {
    const IntVarData &iv = int_vars_[id];
    int32_t v = iv.lb;
    while (v > iv.min_val) {
        Lit l = iv.ge_lit(v);
        if (lit_true_before(l, pos_limit)) return v;
        v--;
    }
    return iv.min_val;
}

int32_t LcgSolver::ub_before(uint16_t id, uint32_t pos_limit) const {
    const IntVarData &iv = int_vars_[id];
    int32_t v = iv.ub;
    while (v < iv.max_val) {
        Lit l = iv.le_lit(v);
        if (lit_true_before(l, pos_limit)) return v;
        v++;
    }
    return iv.max_val;
}

bool LcgSolver::enqueue_lit(Lit p, Reason r) {
    if (has_cp_conflict_) return false;
    LBool cur = value(p);
    if (cur == LBool::True) return true;
    if (cur == LBool::False) {
        /* Immediate conflict! Materialize explanation lazily at current trail cutoff */
        conflict_lits_.clear();
        if (r.kind == ReasonKind::LazyProp) {
            stats_.lazy_explanations++;
            props_[r.prop_id]->explain(*this, p, r, current_trail_size(), conflict_lits_);
        } else {
            conflict_lits_.push(p);
        }
        has_cp_conflict_ = true;
        return false;
    }
    unchecked_enqueue(p, r);
    return true;
}

bool LcgSolver::set_lb(uint16_t iv, int32_t new_lb, Reason r) {
    if (new_lb <= int_vars_[iv].lb) return true;
    return enqueue_lit(ge_lit(iv, new_lb), r);
}

bool LcgSolver::set_ub(uint16_t iv, int32_t new_ub, Reason r) {
    if (new_ub >= int_vars_[iv].ub) return true;
    return enqueue_lit(le_lit(iv, new_ub), r);
}

bool LcgSolver::remove_val(uint16_t iv, int32_t v, Reason r) {
    const IntVarData &d = int_vars_[iv];
    if (v < d.lb || v > d.ub) return true;
    if (v == d.lb) return set_lb(iv, v + 1, r);
    if (v == d.ub) return set_ub(iv, v - 1, r);
    Lit eq = d.eq_lit(v);
    if (!eq.valid()) return true;
    return enqueue_lit(~eq, r);
}

void LcgSolver::trigger_conflict(const Vec<Lit> &conflict_clause) {
    conflict_lits_.clear();
    for (uint32_t i = 0; i < conflict_clause.size(); i++) {
        if (conflict_clause[i] != LIT_FALSE) {
            conflict_lits_.push(conflict_clause[i]);
        }
    }
    has_cp_conflict_ = true;
}

/* -------------------------------------------------------------------------
 * Interleaved SAT 2WL BCP + CP Propagator Fixpoint Loop
 * ------------------------------------------------------------------------- */

bool LcgSolver::propagate_sat() {
    while (qhead_ < trail_.size()) {
        Lit p = trail_[qhead_++];
        stats_.propagations++;

        Vec<Watch> &ws = watches_[p.x];
        uint32_t i = 0, j = 0;
        const uint32_t end = ws.size();

        while (i < end) {
            Watch w = ws[i];
            if (is_true(w.blocker)) {
                ws[j++] = w;
                i++;
                continue;
            }
            if (w.is_binary) {
                ws[j++] = w;
                i++;
                if (is_false(w.blocker)) {
                    conflict_lits_.clear();
                    conflict_lits_.push(w.blocker);
                    conflict_lits_.push(~p);
                    has_cp_conflict_ = true;
                    while (i < end) ws[j++] = ws[i++];
                    ws.shrink(j);
                    qhead_ = trail_.size();
                    return false;
                }
                unchecked_enqueue(w.blocker, Reason::binary(~p));
                continue;
            }

            Clause &c = clauses_[w.cr];
            if (c.deleted) {
                i++;
                continue;
            }
            Lit *lits = lit_pool_.data() + c.lits_offset;
            Lit false_lit = ~p;
            if (lits[0] == false_lit) {
                lits[0] = lits[1];
                lits[1] = false_lit;
            }
            Lit first = lits[0];
            Watch new_w{w.cr, first, false};
            if (first != w.blocker && is_true(first)) {
                ws[j++] = new_w;
                i++;
                continue;
            }

            bool found_replacement = false;
            for (uint32_t k = 2u; k < c.size; k++) {
                if (!is_false(lits[k])) {
                    lits[1] = lits[k];
                    lits[k] = false_lit;
                    watches_[(~lits[1]).x].push(new_w);
                    found_replacement = true;
                    break;
                }
            }
            if (found_replacement) {
                i++;
                continue;
            }

            /* No replacement watch found: unit or conflict! */
            ws[j++] = new_w;
            i++;
            if (is_false(first)) {
                conflict_lits_.clear();
                for (uint32_t k = 0; k < c.size; k++) {
                    conflict_lits_.push(lits[k]);
                }
                if (c.learned) bump_clause_activity(w.cr);
                has_cp_conflict_ = true;
                while (i < end) ws[j++] = ws[i++];
                ws.shrink(j);
                qhead_ = trail_.size();
                return false;
            }
            unchecked_enqueue(first, Reason::clause(w.cr));
        }
        ws.shrink(j);
    }
    return true;
}

bool LcgSolver::propagate_all() {
    has_cp_conflict_ = false;
    while (true) {
        if (!propagate_sat()) {
            /* Clear queued propagators on conflict */
            for (uint32_t i = prop_qhead_; i < prop_queue_.size(); i++) {
                props_[prop_queue_[i]]->in_queue = false;
            }
            prop_queue_.clear();
            prop_qhead_ = 0;
            return false;
        }
        if (prop_qhead_ >= prop_queue_.size()) {
            prop_queue_.clear();
            prop_qhead_ = 0;
            return true;
        }
        uint16_t pid = prop_queue_[prop_qhead_++];
        Propagator *prop = props_[pid];
        prop->in_queue = false;
        stats_.prop_calls++;
        if (!prop->propagate(*this) || has_cp_conflict_) {
            for (uint32_t i = prop_qhead_; i < prop_queue_.size(); i++) {
                props_[prop_queue_[i]]->in_queue = false;
            }
            prop_queue_.clear();
            prop_qhead_ = 0;
            return false;
        }
    }
}

/* -------------------------------------------------------------------------
 * Non-Chronological Backjumping (restores SAT trail + IntVar bounds)
 * ------------------------------------------------------------------------- */

void LcgSolver::backtrack(uint32_t target_level) {
    if (decision_level() <= target_level) return;

    uint32_t trail_cut = trail_lim_[target_level];
    for (uint32_t i = trail_.size(); i > trail_cut; i--) {
        Lit p = trail_[i - 1u];
        Var v = p.var();
        assigns_[v] = LBool::Undef;
        reason_[v] = Reason::decision();
        if (decision_var_[v]) {
            heap_insert(v);
        }
    }
    trail_.shrink(trail_cut);
    trail_lim_.shrink(target_level);
    qhead_ = trail_.size();

    uint32_t bcut = bound_trail_lim_[target_level];
    for (uint32_t i = bound_trail_.size(); i > bcut; i--) {
        const BoundUndo &u = bound_trail_[i - 1u];
        if (u.is_lb) {
            int_vars_[u.int_var].lb = u.old_bound;
        } else {
            int_vars_[u.int_var].ub = u.old_bound;
        }
    }
    bound_trail_.shrink(bcut);
    bound_trail_lim_.shrink(target_level);

    for (uint32_t i = prop_qhead_; i < prop_queue_.size(); i++) {
        props_[prop_queue_[i]]->in_queue = false;
    }
    prop_queue_.clear();
    prop_qhead_ = 0;
    has_cp_conflict_ = false;
}

/* -------------------------------------------------------------------------
 * 1-UIP Conflict Analysis with On-Demand Lazy Clause Materialization
 * ------------------------------------------------------------------------- */

void LcgSolver::analyze_conflict(Vec<Lit> &out_learnt, uint32_t &out_bt_level, uint32_t &out_lbd) {
    out_learnt.clear();
    out_learnt.push(LIT_UNDEF); /* slot 0 reserved for 1-UIP asserting literal */

    uint32_t path_c = 0;
    Lit p = LIT_UNDEF;
    int32_t index = static_cast<int32_t>(trail_.size()) - 1;
    const uint32_t cur_lvl = decision_level();

    Vec<Var> to_clear;
    const Vec<Lit> *cur_clause = &conflict_lits_;

    do {
        uint32_t start = (p == LIT_UNDEF) ? 0u : 1u;
        for (uint32_t i = start; i < cur_clause->size(); i++) {
            Lit q = (*cur_clause)[i];
            if (q == LIT_FALSE || q == LIT_TRUE) continue;
            Var v = q.var();
            uint32_t lvl = level_[v];
            if (lvl == 0) continue;
            if (!seen_[v]) {
                seen_[v] = 1u;
                to_clear.push(v);
                bump_var_activity(v);
                if (lvl >= cur_lvl) {
                    path_c++;
                } else {
                    out_learnt.push(q);
                }
            }
        }

        /* Step backward on trail to next seen literal at current decision level */
        while (index >= 0 && !seen_[trail_[static_cast<uint32_t>(index)].var()]) {
            index--;
        }
        p = trail_[static_cast<uint32_t>(index--)];
        Var pv = p.var();
        seen_[pv] = 0u;
        path_c--;

        if (path_c == 0) break;

        /* Materialize reason for `p` (clause, binary, OR lazy CP propagator explanation!) */
        const Reason &r = reason_[pv];
        explain_buf_.clear();
        if (r.kind == ReasonKind::Clause) {
            const Clause &c = clauses_[r.data0];
            if (c.learned) bump_clause_activity(r.data0);
            const Lit *cl = lit_pool_.data() + c.lits_offset;
            for (uint32_t k = 0; k < c.size; k++) {
                explain_buf_.push(cl[k]);
            }
        } else if (r.kind == ReasonKind::Binary) {
            explain_buf_.push(p);
            explain_buf_.push(Lit(r.data0));
        } else if (r.kind == ReasonKind::LazyProp) {
            stats_.lazy_explanations++;
            props_[r.prop_id]->explain(*this, p, r, trail_pos_[pv], explain_buf_);
        }
        cur_clause = &explain_buf_;
    } while (true);

    out_learnt[0] = ~p;

    /* Local self-subsuming clause minimization (for SAT-reason antecedents) */
    uint32_t j = 1u;
    for (uint32_t i = 1u; i < out_learnt.size(); i++) {
        if (!lit_redundant(out_learnt[i])) {
            out_learnt[j++] = out_learnt[i];
        }
    }
    out_learnt.shrink(j);

    for (uint32_t i = 0; i < to_clear.size(); i++) {
        seen_[to_clear[i]] = 0u;
    }

    /* Compute backjump level and move highest-level literal to position 1 for 2WL */
    if (out_learnt.size() == 1u) {
        out_bt_level = 0;
        out_lbd = 1u;
    } else {
        uint32_t max_i = 1u;
        out_bt_level = level_[out_learnt[1].var()];
        for (uint32_t i = 2u; i < out_learnt.size(); i++) {
            uint32_t lvl = level_[out_learnt[i].var()];
            if (lvl > out_bt_level) {
                out_bt_level = lvl;
                max_i = i;
            }
        }
        swap_val(out_learnt[1], out_learnt[max_i]);
        out_lbd = compute_lbd(out_learnt);
    }

    var_inc_ *= (1.0f / 0.95f);
    clause_inc_ *= (1.0f / 0.999f);
}

bool LcgSolver::lit_redundant(Lit p) {
    const Reason &r = reason_[p.var()];
    if (r.kind == ReasonKind::Decision || r.kind == ReasonKind::LazyProp) {
        return false;
    }
    if (r.kind == ReasonKind::Binary) {
        Lit other = Lit(r.data0);
        Var ov = other.var();
        return level_[ov] == 0 || seen_[ov] != 0;
    }
    const Clause &c = clauses_[r.data0];
    const Lit *cl = lit_pool_.data() + c.lits_offset;
    for (uint32_t k = 1u; k < c.size; k++) {
        Var v = cl[k].var();
        if (level_[v] != 0 && !seen_[v]) return false;
    }
    return true;
}

uint32_t LcgSolver::compute_lbd(const Vec<Lit> &lits) {
    lbd_counter_++;
    uint32_t lbd = 0;
    for (uint32_t i = 0; i < lits.size(); i++) {
        uint32_t lvl = level_[lits[i].var()];
        if (lvl > 0 && lbd_stamp_[lvl] != lbd_counter_) {
            lbd_stamp_[lvl] = lbd_counter_;
            lbd++;
        }
    }
    return lbd;
}

/* -------------------------------------------------------------------------
 * VSIDS Max-Heap, SIMD128 Activity Rescaling, and Learned-Clause Reduction
 * ------------------------------------------------------------------------- */

void LcgSolver::heap_sift_up(uint32_t idx) {
    Var v = heap_[idx];
    float act = activity_[v];
    while (idx > 0) {
        uint32_t parent = (idx - 1u) >> 1;
        Var pv = heap_[parent];
        if (activity_[pv] >= act) break;
        heap_[idx] = pv;
        heap_pos_[pv] = static_cast<int32_t>(idx);
        idx = parent;
    }
    heap_[idx] = v;
    heap_pos_[v] = static_cast<int32_t>(idx);
}

void LcgSolver::heap_sift_down(uint32_t idx) {
    Var v = heap_[idx];
    float act = activity_[v];
    uint32_t sz = heap_.size();
    while (true) {
        uint32_t left = (idx << 1) + 1u;
        if (left >= sz) break;
        uint32_t right = left + 1u;
        uint32_t child = (right < sz && activity_[heap_[right]] > activity_[heap_[left]])
                             ? right
                             : left;
        if (act >= activity_[heap_[child]]) break;
        heap_[idx] = heap_[child];
        heap_pos_[heap_[child]] = static_cast<int32_t>(idx);
        idx = child;
    }
    heap_[idx] = v;
    heap_pos_[v] = static_cast<int32_t>(idx);
}

void LcgSolver::heap_insert(Var v) {
    if (heap_pos_[v] >= 0) return;
    uint32_t idx = heap_.size();
    heap_.push(v);
    heap_pos_[v] = static_cast<int32_t>(idx);
    heap_sift_up(idx);
}

Var LcgSolver::heap_pop_max() {
    Var top = heap_[0];
    heap_pos_[top] = -1;
    Var last = heap_.back();
    heap_.pop();
    if (!heap_.empty()) {
        heap_[0] = last;
        heap_pos_[last] = 0;
        heap_sift_down(0);
    }
    return top;
}

void LcgSolver::rescale_var_activities_simd() {
    const float scale = 1e-20f;
    v128_t vscale = wasm_f32x4_splat(scale);
    uint32_t n = activity_.size();
    float *ptr = activity_.data();
    uint32_t i = 0;
    for (; i + 4u <= n; i += 4u) {
        v128_t v = wasm_v128_load(ptr + i);
        wasm_v128_store(ptr + i, wasm_f32x4_mul(v, vscale));
    }
    for (; i < n; i++) {
        ptr[i] *= scale;
    }
    var_inc_ *= scale;
}

void LcgSolver::bump_var_activity(Var v) {
    activity_[v] += var_inc_;
    if (activity_[v] > 1e20f) {
        rescale_var_activities_simd();
    }
    if (heap_pos_[v] >= 0) {
        heap_sift_up(static_cast<uint32_t>(heap_pos_[v]));
    }
}

void LcgSolver::rescale_clause_activities() {
    const float scale = 1e-20f;
    for (uint32_t i = 0; i < learned_refs_.size(); i++) {
        clauses_[learned_refs_[i]].activity *= scale;
    }
    clause_inc_ *= scale;
}

void LcgSolver::bump_clause_activity(ClauseRef cr) {
    clauses_[cr].activity += clause_inc_;
    if (clauses_[cr].activity > 1e20f) {
        rescale_clause_activities();
    }
}

void LcgSolver::reduce_learned_db() {
    /* Mark locked clauses currently serving as reasons on the trail */
    Vec<uint8_t> locked;
    locked.resize(clauses_.size(), 0);
    for (uint32_t i = 0; i < trail_.size(); i++) {
        const Reason &r = reason_[trail_[i].var()];
        if (r.kind == ReasonKind::Clause) {
            locked[r.data0] = 1u;
        }
    }

    /* Compute quantized activity threshold (exercises saturating float-to-int!) */
    float sum_act = 0.0f;
    uint32_t eligible = 0;
    for (uint32_t i = 0; i < learned_refs_.size(); i++) {
        const Clause &c = clauses_[learned_refs_[i]];
        if (!c.deleted && !locked[learned_refs_[i]] && c.lbd > 3u && c.size > 2u) {
            sum_act += c.activity;
            eligible++;
        }
    }
    if (eligible < 64u) return;
    int32_t threshold_q = static_cast<int32_t>((sum_act / static_cast<float>(eligible)) * 1024.0f);

    uint32_t keep = 0;
    for (uint32_t i = 0; i < learned_refs_.size(); i++) {
        ClauseRef cr = learned_refs_[i];
        Clause &c = clauses_[cr];
        if (c.deleted) continue;
        int32_t act_q = static_cast<int32_t>(c.activity * 1024.0f);
        bool drop = !locked[cr] && c.lbd > 3u && c.size > 2u && act_q <= threshold_q;
        if (drop) {
            c.deleted = 1u;
            Lit l0 = lit_pool_[c.lits_offset];
            Lit l1 = lit_pool_[c.lits_offset + 1u];
            detach_watch(~l0, cr);
            detach_watch(~l1, cr);
        } else {
            learned_refs_[keep++] = cr;
        }
    }
    learned_refs_.shrink(keep);
    learned_limit_ += 256u;
}

Lit LcgSolver::pick_branch_lit() {
    /* First pick highest-VSIDS unassigned Bool variable from the heap */
    while (!heap_.empty()) {
        Var v = heap_pop_max();
        if (assigns_[v] == LBool::Undef && decision_var_[v]) {
            return Lit(v, polarity_[v] != 0);
        }
    }
    /* Fallback: if any IntVar is still unfixed, split its domain at midpoint */
    for (uint16_t iv = 0; iv < int_vars_.size(); iv++) {
        if (!is_fixed(iv)) {
            int32_t mid = lb(iv) + ((ub(iv) - lb(iv)) >> 1);
            Lit l = le_lit(iv, mid);
            if (is_undef(l)) return l;
        }
    }
    return LIT_UNDEF;
}

uint32_t LcgSolver::luby(uint32_t i) {
    uint32_t size = 1u, seq = 0u;
    while (size < i + 1u) {
        seq++;
        size = 2u * size + 1u;
    }
    while (size - 1u != i) {
        size = (size - 1u) >> 1;
        seq--;
        i = i % size;
    }
    return 1u << seq;
}

bool LcgSolver::solve(uint64_t conflict_budget) {
    if (!ok_) return false;
    backtrack(0);

    /* Ensure all propagators run at root */
    for (uint16_t pid = 0; pid < props_.size(); pid++) {
        enqueue_propagator(pid);
    }

    uint64_t start_conflicts = stats_.conflicts;
    uint32_t restart_idx = 0;
    uint64_t next_restart = start_conflicts + static_cast<uint64_t>(luby(restart_idx)) * 64u;
    Vec<Lit> learnt;

    while (true) {
        if (!propagate_all()) {
            stats_.conflicts++;
            if (decision_level() == 0) {
                ok_ = false;
                return false;
            }
            if (stats_.conflicts - start_conflicts > conflict_budget) {
                return false;
            }

            uint32_t bt_level = 0;
            uint32_t lbd = 0;
            analyze_conflict(learnt, bt_level, lbd);
            backtrack(bt_level);

            if (learnt.size() == 1u) {
                unchecked_enqueue(learnt[0], Reason::decision());
            } else {
                ClauseRef cr = alloc_clause(learnt, true, lbd);
                attach_clause(cr);
                learned_refs_.push(cr);
                stats_.learned_clauses++;
                bump_clause_activity(cr);
                if (learnt.size() == 2u) {
                    unchecked_enqueue(learnt[0], Reason::binary(learnt[1]));
                } else {
                    unchecked_enqueue(learnt[0], Reason::clause(cr));
                }
            }
            continue;
        }

        if (stats_.conflicts >= next_restart) {
            backtrack(0);
            stats_.restarts++;
            restart_idx++;
            next_restart = stats_.conflicts + static_cast<uint64_t>(luby(restart_idx)) * 64u;
            if (learned_refs_.size() > learned_limit_) {
                reduce_learned_db();
            }
            continue;
        }

        Lit dec = pick_branch_lit();
        if (!dec.valid()) {
            /* All SAT & IntVar variables assigned and all CP propagators satisfied! */
            return true;
        }
        stats_.decisions++;
        trail_lim_.push(trail_.size());
        bound_trail_lim_.push(bound_trail_.size());
        unchecked_enqueue(dec, Reason::decision());
    }
}

} // namespace lcg
