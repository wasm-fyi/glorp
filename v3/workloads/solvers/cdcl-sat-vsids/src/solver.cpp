#include "solver.hpp"
#include <wasm_simd128.h>
#include "xxhash.h"

namespace sat {

namespace {

inline uint32_t abstract_level(uint32_t lvl) {
    return 1u << (lvl & 31u);
}

// Deterministic insertion + heapsort for reduceDB clause eviction
void sift_down_clauses(CRef* arr, uint32_t start, uint32_t end, const ClauseArena& ca) {
    auto better = [&](CRef a, CRef b) {
        const Clause& ca_a = ca[a];
        const Clause& ca_b = ca[b];
        if (ca_a.lbd() != ca_b.lbd()) return ca_a.lbd() < ca_b.lbd();
        if (ca_a.activity != ca_b.activity) return ca_a.activity > ca_b.activity;
        return a < b;
    };
    uint32_t root = start;
    while ((root << 1) + 1u <= end) {
        uint32_t child = (root << 1) + 1u;
        uint32_t swap_idx = root;
        // Max-heap by "worse" so worst clauses end up at front or back cleanly:
        // We want ascending order of (lbd asc, activity desc), so heap puts "better" elements earlier -> max-heap puts "worse" at top.
        if (better(arr[swap_idx], arr[child])) swap_idx = child;
        if (child + 1u <= end && better(arr[swap_idx], arr[child + 1u])) swap_idx = child + 1u;
        if (swap_idx == root) return;
        CRef tmp = arr[root];
        arr[root] = arr[swap_idx];
        arr[swap_idx] = tmp;
        root = swap_idx;
    }
}

void sort_learnts(CRef* arr, uint32_t n, const ClauseArena& ca) {
    if (n <= 1u) return;
    for (int32_t start = static_cast<int32_t>((n - 2u) >> 1); start >= 0; --start) {
        sift_down_clauses(arr, static_cast<uint32_t>(start), n - 1u, ca);
    }
    for (uint32_t end = n - 1u; end > 0u; --end) {
        CRef tmp = arr[end];
        arr[end] = arr[0];
        arr[0] = tmp;
        sift_down_clauses(arr, 0u, end - 1u, ca);
    }
}

void sort_lits(Lit* a, uint32_t n) {
    for (uint32_t i = 1u; i < n; ++i) {
        Lit key = a[i];
        uint32_t j = i;
        while (j > 0u && key.x < a[j - 1u].x) {
            a[j] = a[j - 1u];
            --j;
        }
        a[j] = key;
    }
}

} // namespace

CdclSolver::CdclSolver()
    : ok_(true),
      num_vars_(0u),
      qhead_(0u),
      var_inc_(1.0f),
      var_decay_(0.95f),
      clause_inc_(1.0f),
      clause_decay_(0.999f),
      lbd_token_(1u),
      max_learnts_(256u),
      learnt_inc_(128u),
      restart_first_(64u) {
    order_heap_.init(&activity_);
}

CdclSolver::~CdclSolver() = default;

void CdclSolver::reset(uint32_t num_vars) {
    watches_.clear();
    bin_watches_.clear();

    ok_ = true;
    num_vars_ = 0u;
    ca_.reset(32768u);
    clauses_.clear();
    learnts_.clear();
    assigns_.clear();
    polarity_.clear();
    reason_.clear();
    level_.clear();
    trail_.clear();
    trail_lim_.clear();
    qhead_ = 0u;
    activity_.clear();
    var_inc_ = 1.0f;
    var_decay_ = 0.95f;
    clause_inc_ = 1.0f;
    clause_decay_ = 0.999f;
    order_heap_.init(&activity_);
    seen_.clear();
    lbd_stamp_.clear();
    lbd_token_ = 1u;
    analyze_stack_.clear();
    analyze_toclear_.clear();
    learnt_clause_.clear();
    add_tmp_.clear();
    model_.clear();
    stats_ = SolverStats{};

    max_learnts_ = 256u;
    learnt_inc_ = 128u;
    restart_first_ = 64u;

    // Pre-allocate variable slots
    watches_.reserve(num_vars * 2u);
    bin_watches_.reserve(num_vars * 2u);
    for (uint32_t i = 0; i < num_vars; ++i) {
        new_var(false);
    }
}

Var CdclSolver::new_var(bool default_polarity) {
    Var v = static_cast<Var>(num_vars_++);
    assigns_.push(LBool::Undef);
    polarity_.push(default_polarity ? 1u : 0u);
    reason_.push(kCRefUndef);
    level_.push(0u);
    activity_.push(0.0f);
    seen_.push(0u);
    lbd_stamp_.push(0u);

    uint32_t widx = watches_.size();
    watches_.resize(widx + 2u);
    bin_watches_.resize(widx + 2u);

    order_heap_.insert(v);
    return v;
}

bool CdclSolver::add_clause(const Lit* lits, uint32_t len) {
    if (!ok_) return false;
    add_tmp_.clear();
    for (uint32_t i = 0; i < len; ++i) add_tmp_.push(lits[i]);
    sort_lits(add_tmp_.data(), add_tmp_.size());

    Lit prev = kLitUndef;
    uint32_t j = 0u;
    for (uint32_t i = 0; i < add_tmp_.size(); ++i) {
        Lit p = add_tmp_[i];
        LBool val = value(p);
        if (val == LBool::True || p == ~prev) {
            return true; // tautology or already satisfied
        }
        if (val != LBool::False && p != prev) {
            add_tmp_[j++] = p;
            prev = p;
        }
    }
    add_tmp_.shrink(add_tmp_.size() - j);

    if (add_tmp_.empty()) {
        ok_ = false;
        return false;
    }
    if (add_tmp_.size() == 1u) {
        unchecked_enqueue(add_tmp_[0], kCRefUndef);
        ok_ = (propagate() == kCRefUndef);
        return ok_;
    }

    CRef cr = ca_.alloc(add_tmp_.data(), add_tmp_.size(), false, add_tmp_.size());
    clauses_.push(cr);
    attach_clause(cr);

    // Also mirror binary clauses into compact binary watch list for fast BCP
    if (add_tmp_.size() == 2u) {
        Lit l0 = add_tmp_[0];
        Lit l1 = add_tmp_[1];
        bin_watches_[static_cast<uint32_t>((~l0).idx())].push(l1);
        bin_watches_[static_cast<uint32_t>((~l1).idx())].push(l0);
    }
    return true;
}

void CdclSolver::attach_clause(CRef cr) {
    const Clause& c = ca_[cr];
    watches_[static_cast<uint32_t>((~c[0]).idx())].push(Watcher(cr, c[1]));
    watches_[static_cast<uint32_t>((~c[1]).idx())].push(Watcher(cr, c[0]));
}

void CdclSolver::detach_clause(CRef cr) {
    const Clause& c = ca_[cr];
    auto remove_watch = [&](Lit p) {
        Vec<Watcher>& ws = watches_[static_cast<uint32_t>(p.idx())];
        for (uint32_t i = 0; i < ws.size(); ++i) {
            if (ws[i].cref == cr) {
                ws[i] = ws.back();
                ws.pop();
                return;
            }
        }
    };
    remove_watch(~c[0]);
    remove_watch(~c[1]);
}

void CdclSolver::unchecked_enqueue(Lit p, CRef from) {
    Var v = p.var();
    assigns_[static_cast<uint32_t>(v)] = p.sign() ? LBool::False : LBool::True;
    reason_[static_cast<uint32_t>(v)] = from;
    level_[static_cast<uint32_t>(v)] = decision_level();
    trail_.push(p);
}

void CdclSolver::cancel_until(uint32_t lvl) {
    if (decision_level() <= lvl) return;
    uint32_t stop = trail_lim_[lvl];
    for (int32_t i = static_cast<int32_t>(trail_.size()) - 1; i >= static_cast<int32_t>(stop); --i) {
        Lit p = trail_[static_cast<uint32_t>(i)];
        Var v = p.var();
        // Phase saving: remember the literal polarity before unassigning
        polarity_[static_cast<uint32_t>(v)] = p.sign() ? 1u : 0u;
        assigns_[static_cast<uint32_t>(v)] = LBool::Undef;
        reason_[static_cast<uint32_t>(v)] = kCRefUndef;
        if (!order_heap_.in_heap(v)) {
            order_heap_.insert(v);
        }
    }
    qhead_ = stop;
    trail_.shrink(trail_.size() - stop);
    trail_lim_.shrink(trail_lim_.size() - lvl);
}

// Wasm 3.0 relaxed-simd literal scan for long clauses (size >= 8):
// Checks 4 literals in parallel, returning the index of the first literal
// whose value is NOT False (i.e., True or Undef), or -1 if all are False.
int32_t CdclSolver::find_non_false_simd(const Lit* lits, uint32_t start, uint32_t end) const {
    const uint8_t* assigns = reinterpret_cast<const uint8_t*>(assigns_.data());
    v128_t v_false = wasm_i32x4_splat(static_cast<int32_t>(LBool::False));
    v128_t v_one = wasm_i32x4_splat(1);
    v128_t v_undef = wasm_i32x4_splat(static_cast<int32_t>(LBool::Undef));

    uint32_t k = start;
    for (; k + 4u <= end; k += 4u) {
        int32_t l0 = lits[k].x;
        int32_t l1 = lits[k + 1u].x;
        int32_t l2 = lits[k + 2u].x;
        int32_t l3 = lits[k + 3u].x;

        v128_t raw_a = wasm_i32x4_make(
            static_cast<int32_t>(assigns[static_cast<uint32_t>(l0 >> 1)]),
            static_cast<int32_t>(assigns[static_cast<uint32_t>(l1 >> 1)]),
            static_cast<int32_t>(assigns[static_cast<uint32_t>(l2 >> 1)]),
            static_cast<int32_t>(assigns[static_cast<uint32_t>(l3 >> 1)])
        );
        v128_t signs = wasm_i32x4_make(l0 & 1, l1 & 1, l2 & 1, l3 & 1);
        v128_t is_undef = wasm_i32x4_eq(raw_a, v_undef);
        v128_t flipped = wasm_v128_xor(raw_a, wasm_v128_and(signs, v_one));
        // Wasm 3.0 relaxed_laneselect: preserves Undef if unassigned, else XORs with sign
        v128_t lit_vals = wasm_i32x4_relaxed_laneselect(v_undef, flipped, is_undef);
        v128_t not_false = wasm_i32x4_ne(lit_vals, v_false);
        int32_t mask = wasm_i32x4_bitmask(not_false);
        if (mask != 0) {
            return static_cast<int32_t>(k + static_cast<uint32_t>(__builtin_ctz(static_cast<unsigned>(mask))));
        }
    }
    for (; k < end; ++k) {
        if (value(lits[k]) != LBool::False) {
            return static_cast<int32_t>(k);
        }
    }
    return -1;
}

CRef CdclSolver::propagate() {
    CRef confl = kCRefUndef;
    uint32_t num_props = 0u;

    while (qhead_ < trail_.size()) {
        Lit p = trail_[qhead_++];
        ++num_props;
        Lit false_lit = ~p;

        Vec<Watcher>& ws = watches_[static_cast<uint32_t>(p.idx())];
        uint32_t i = 0u;
        uint32_t j = 0u;
        uint32_t end = ws.size();

        while (i < end) {
            Lit blocker = ws[i].blocker;
            if (value(blocker) == LBool::True) {
                ws[j++] = ws[i++];
                continue;
            }

            CRef cr = ws[i].cref;
            Clause& c = ca_[cr];
            if (c.deleted()) {
                ++i;
                continue;
            }

            // Ensure false_lit is in c[1]
            if (c[0] == false_lit) {
                c[0] = c[1];
                c[1] = false_lit;
            }
            ++i;

            Lit first = c[0];
            Watcher w(cr, first);
            if (first != blocker && value(first) == LBool::True) {
                ws[j++] = w;
                continue;
            }

            uint32_t csz = c.size();
            if (csz == 2u) {
                // Binary clause fast path
                ws[j++] = w;
                if (value(first) == LBool::False) {
                    confl = cr;
                    qhead_ = trail_.size();
                    while (i < end) ws[j++] = ws[i++];
                } else {
                    ++stats_.binary_props;
                    unchecked_enqueue(first, cr);
                }
                continue;
            }

            // Search for a replacement watch literal in c[2..csz)
            int32_t repl = -1;
            if (csz >= 10u) {
                repl = find_non_false_simd(c.lits, 2u, csz);
            } else {
                for (uint32_t k = 2u; k < csz; ++k) {
                    if (value(c[k]) != LBool::False) {
                        repl = static_cast<int32_t>(k);
                        break;
                    }
                }
            }

            if (repl >= 0) {
                uint32_t k = static_cast<uint32_t>(repl);
                c[1] = c[k];
                c[k] = false_lit;
                watches_[static_cast<uint32_t>((~c[1]).idx())].push(w);
                continue;
            }

            // Clause is unit or conflicting under current assignment
            ws[j++] = w;
            if (value(first) == LBool::False) {
                confl = cr;
                qhead_ = trail_.size();
                while (i < end) ws[j++] = ws[i++];
            } else {
                unchecked_enqueue(first, cr);
            }
        }
        ws.shrink(i - j);
    }

    stats_.propagations += num_props;
    return confl;
}

uint32_t CdclSolver::compute_lbd(const Vec<Lit>& lits) {
    ++lbd_token_;
    if (lbd_token_ == 0u) {
        for (uint32_t i = 0; i < lbd_stamp_.size(); ++i) lbd_stamp_[i] = 0u;
        lbd_token_ = 1u;
    }
    uint32_t lbd = 0u;
    for (uint32_t i = 0; i < lits.size(); ++i) {
        uint32_t lv = level_[static_cast<uint32_t>(lits[i].var())];
        if (lv > 0u && lbd_stamp_[lv] != lbd_token_) {
            lbd_stamp_[lv] = lbd_token_;
            ++lbd;
        }
    }
    return lbd == 0u ? 1u : lbd;
}

bool CdclSolver::lit_redundant(Lit p, uint32_t abstract_levels) {
    analyze_stack_.clear();
    analyze_stack_.push(p);
    uint32_t top = analyze_toclear_.size();

    while (!analyze_stack_.empty()) {
        Lit cur = analyze_stack_.back();
        analyze_stack_.pop();
        CRef r = reason_[static_cast<uint32_t>(cur.var())];
        if (r == kCRefUndef) {
            for (uint32_t j = top; j < analyze_toclear_.size(); ++j) {
                seen_[static_cast<uint32_t>(analyze_toclear_[j].var())] = 0u;
            }
            analyze_toclear_.shrink(analyze_toclear_.size() - top);
            return false;
        }

        const Clause& c = ca_[r];
        for (uint32_t i = 1u; i < c.size(); ++i) {
            Lit q = c[i];
            Var qv = q.var();
            if (!seen_[static_cast<uint32_t>(qv)] && level_[static_cast<uint32_t>(qv)] > 0u) {
                if (reason_[static_cast<uint32_t>(qv)] != kCRefUndef &&
                    (abstract_level(level_[static_cast<uint32_t>(qv)]) & abstract_levels) != 0u) {
                    seen_[static_cast<uint32_t>(qv)] = 1u;
                    analyze_stack_.push(q);
                    analyze_toclear_.push(q);
                } else {
                    for (uint32_t j = top; j < analyze_toclear_.size(); ++j) {
                        seen_[static_cast<uint32_t>(analyze_toclear_[j].var())] = 0u;
                    }
                    analyze_toclear_.shrink(analyze_toclear_.size() - top);
                    return false;
                }
            }
        }
    }
    return true;
}

void CdclSolver::analyze(CRef confl, Vec<Lit>& out_learnt, uint32_t& out_btlevel, uint32_t& out_lbd) {
    out_learnt.clear();
    out_learnt.push(kLitUndef); // placeholder for asserting 1-UIP literal

    int32_t path_c = 0;
    Lit p = kLitUndef;
    int32_t idx = static_cast<int32_t>(trail_.size()) - 1;
    uint32_t cur_lvl = decision_level();

    do {
        Clause& c = ca_[confl];
        if (c.learnt()) {
            clause_bump_activity(c);
            // Dynamic LBD recomputation (Glucose-style)
            if (c.lbd() > 2u) {
                ++lbd_token_;
                if (lbd_token_ == 0u) {
                    for (uint32_t t = 0; t < lbd_stamp_.size(); ++t) lbd_stamp_[t] = 0u;
                    lbd_token_ = 1u;
                }
                uint32_t nlbd = 0u;
                for (uint32_t k = 0; k < c.size(); ++k) {
                    uint32_t lv = level_[static_cast<uint32_t>(c[k].var())];
                    if (lv > 0u && lbd_stamp_[lv] != lbd_token_) {
                        lbd_stamp_[lv] = lbd_token_;
                        ++nlbd;
                    }
                }
                if (nlbd > 0u && nlbd < c.lbd()) {
                    c.set_lbd(nlbd);
                }
            }
        }

        uint32_t start = (p == kLitUndef) ? 0u : 1u;
        for (uint32_t j = start; j < c.size(); ++j) {
            Lit q = c[j];
            Var qv = q.var();
            uint32_t qlvl = level_[static_cast<uint32_t>(qv)];
            if (!seen_[static_cast<uint32_t>(qv)] && qlvl > 0u) {
                var_bump_activity(qv);
                seen_[static_cast<uint32_t>(qv)] = 1u;
                if (qlvl >= cur_lvl) {
                    ++path_c;
                } else {
                    out_learnt.push(q);
                }
            }
        }

        // Walk back along trail to next marked variable
        while (!seen_[static_cast<uint32_t>(trail_[static_cast<uint32_t>(idx--)].var())]) {}
        p = trail_[static_cast<uint32_t>(idx + 1)];
        confl = reason_[static_cast<uint32_t>(p.var())];
        seen_[static_cast<uint32_t>(p.var())] = 0u;
        --path_c;
    } while (path_c > 0);

    out_learnt[0] = ~p;

    // Recursive clause minimization (MiniSat/Glucose)
    out_learnt.copy_to(analyze_toclear_);
    uint32_t abs_levels = 0u;
    for (uint32_t i = 1u; i < out_learnt.size(); ++i) {
        abs_levels |= abstract_level(level_[static_cast<uint32_t>(out_learnt[i].var())]);
    }

    uint32_t new_sz = 1u;
    for (uint32_t i = 1u; i < out_learnt.size(); ++i) {
        Lit q = out_learnt[i];
        if (reason_[static_cast<uint32_t>(q.var())] == kCRefUndef || !lit_redundant(q, abs_levels)) {
            out_learnt[new_sz++] = q;
        } else {
            ++stats_.minimized_lits;
        }
    }
    out_learnt.shrink(out_learnt.size() - new_sz);

    // Compute backtrack level and move second-highest-level literal into out_learnt[1]
    if (out_learnt.size() == 1u) {
        out_btlevel = 0u;
    } else {
        uint32_t max_i = 1u;
        uint32_t max_lvl = level_[static_cast<uint32_t>(out_learnt[1].var())];
        for (uint32_t i = 2u; i < out_learnt.size(); ++i) {
            uint32_t lv = level_[static_cast<uint32_t>(out_learnt[i].var())];
            if (lv > max_lvl) {
                max_lvl = lv;
                max_i = i;
            }
        }
        Lit tmp = out_learnt[max_i];
        out_learnt[max_i] = out_learnt[1];
        out_learnt[1] = tmp;
        out_btlevel = max_lvl;
    }

    out_lbd = compute_lbd(out_learnt);

    // Bump variables in reason clauses of low-LBD learnts (secondary EVSIDS boost)
    if (out_lbd <= 4u) {
        for (uint32_t i = 1u; i < out_learnt.size(); ++i) {
            CRef r = reason_[static_cast<uint32_t>(out_learnt[i].var())];
            if (r != kCRefUndef && ca_[r].learnt()) {
                var_bump_activity(out_learnt[i].var(), 0.5f);
            }
        }
    }

    for (uint32_t j = 0; j < analyze_toclear_.size(); ++j) {
        seen_[static_cast<uint32_t>(analyze_toclear_[j].var())] = 0u;
    }
}

void CdclSolver::var_bump_activity(Var v, float mult) {
    float& act = activity_[static_cast<uint32_t>(v)];
    act += var_inc_ * mult;
    if (act > 1e20f) {
        EvsidsHeap::rescale_activities_simd(activity_, 1e-20f);
        var_inc_ *= 1e-20f;
    }
    if (order_heap_.in_heap(v)) {
        order_heap_.increase(v);
    }
}

void CdclSolver::var_decay_activity() {
    var_inc_ *= (1.0f / var_decay_);
    if (var_inc_ > 1e20f) {
        EvsidsHeap::rescale_activities_simd(activity_, 1e-20f);
        var_inc_ *= 1e-20f;
    }
}

void CdclSolver::clause_bump_activity(Clause& c) {
    c.activity += clause_inc_;
    if (c.activity > 1e20f) {
        for (uint32_t i = 0; i < learnts_.size(); ++i) {
            ca_[learnts_[i]].activity *= 1e-20f;
        }
        clause_inc_ *= 1e-20f;
    }
}

void CdclSolver::clause_decay_activity() {
    clause_inc_ *= (1.0f / clause_decay_);
    if (clause_inc_ > 1e20f) {
        for (uint32_t i = 0; i < learnts_.size(); ++i) {
            ca_[learnts_[i]].activity *= 1e-20f;
        }
        clause_inc_ *= 1e-20f;
    }
}

Lit CdclSolver::pick_branch_lit() {
    Var next = kVarUndef;
    while (next == kVarUndef || value(next) != LBool::Undef) {
        if (order_heap_.empty()) {
            return kLitUndef;
        }
        next = order_heap_.pop_max();
    }
    return Lit::make(next, polarity_[static_cast<uint32_t>(next)] != 0u);
}

void CdclSolver::reduce_db() {
    ++stats_.db_reductions;
    sort_learnts(learnts_.data(), learnts_.size(), ca_);

    uint32_t keep_target = learnts_.size() / 2u;
    uint32_t j = 0u;
    for (uint32_t i = 0; i < learnts_.size(); ++i) {
        CRef cr = learnts_[i];
        const Clause& c = ca_[cr];
        bool locked = (value(c[0]) == LBool::True && reason_[static_cast<uint32_t>(c[0].var())] == cr);
        // Protect binary clauses, glue clauses (LBD <= 2), locked reasons, and top half
        if (c.size() <= 2u || c.lbd() <= 2u || locked || i < keep_target) {
            learnts_[j++] = cr;
        } else {
            detach_clause(cr);
            ca_.free_clause(cr);
        }
    }
    learnts_.shrink(learnts_.size() - j);
    check_garbage();
}

void CdclSolver::garbage_collect() {
    ++stats_.arena_gcs;
    ClauseArena to;
    uint32_t live = ca_.size_words() > ca_.wasted_words() ? (ca_.size_words() - ca_.wasted_words()) : 1024u;
    to.reset(live + 1024u);

    for (uint32_t v = 0; v < num_vars_; ++v) {
        if (assigns_[v] != LBool::Undef && reason_[v] != kCRefUndef) {
            ca_.reloc(reason_[v], to);
        }
    }
    for (uint32_t i = 0; i < learnts_.size(); ++i) {
        ca_.reloc(learnts_[i], to);
    }
    for (uint32_t i = 0; i < clauses_.size(); ++i) {
        ca_.reloc(clauses_[i], to);
    }

    for (uint32_t l = 0; l < watches_.size(); ++l) {
        Vec<Watcher>& ws = watches_[l];
        uint32_t j = 0u;
        for (uint32_t i = 0; i < ws.size(); ++i) {
            if (!ca_[ws[i].cref].deleted()) {
                ca_.reloc(ws[i].cref, to);
                ws[j++] = ws[i];
            }
        }
        ws.shrink(ws.size() - j);
    }

    ca_.swap_with(to);
}

void CdclSolver::check_garbage() {
    if (ca_.wasted_words() * 4u > ca_.size_words() && ca_.wasted_words() > 2048u) {
        garbage_collect();
    }
}

uint64_t CdclSolver::luby(uint32_t x) {
    uint32_t size = 1u;
    uint32_t seq = 0u;
    while (size < x + 1u) {
        ++seq;
        size = 2u * size + 1u;
    }
    while (size - 1u != x) {
        size = (size - 1u) >> 1;
        --seq;
        x = x % size;
    }
    return 1ULL << seq;
}

// ============================================================================
// Wasm 3.0 Mutual Tail-Call CDCL State Machine (__attribute__((musttail)))
// ============================================================================

Status CdclSolver::step_propagate(SearchCtx* ctx) {
    CdclSolver* s = ctx->solver;
    CRef confl = s->propagate();
    if (confl != kCRefUndef) {
        ctx->confl = confl;
        [[clang::musttail]] return step_conflict(ctx);
    }
    if (ctx->conflicts_since_restart >= ctx->restart_limit) {
        [[clang::musttail]] return step_restart(ctx);
    }
    if (s->learnts_.size() > s->max_learnts_ + s->trail_.size()) {
        s->reduce_db();
        s->max_learnts_ += s->learnt_inc_;
    }
    [[clang::musttail]] return step_decide(ctx);
}

Status CdclSolver::step_conflict(SearchCtx* ctx) {
    CdclSolver* s = ctx->solver;
    ++s->stats_.conflicts;
    ++ctx->conflicts_since_restart;

    if (s->decision_level() == 0u) {
        s->ok_ = false;
        return Status::Unsat;
    }
    if (s->stats_.conflicts >= ctx->conflict_budget) {
        return Status::Unknown;
    }

    uint32_t bt_level = 0u;
    uint32_t lbd = 0u;
    s->analyze(ctx->confl, s->learnt_clause_, bt_level, lbd);
    s->cancel_until(bt_level);

    ++s->stats_.learned_clauses;
    s->stats_.lbd_sum += lbd;
    if (lbd <= 2u) ++s->stats_.glue_clauses;

    if (s->learnt_clause_.size() == 1u) {
        s->unchecked_enqueue(s->learnt_clause_[0], kCRefUndef);
    } else {
        CRef cr = s->ca_.alloc(s->learnt_clause_.data(), s->learnt_clause_.size(), true, lbd);
        s->learnts_.push(cr);
        s->attach_clause(cr);
        s->clause_bump_activity(s->ca_[cr]);
        s->unchecked_enqueue(s->learnt_clause_[0], cr);
    }

    s->var_decay_activity();
    s->clause_decay_activity();

    [[clang::musttail]] return step_propagate(ctx);
}

Status CdclSolver::step_restart(SearchCtx* ctx) {
    CdclSolver* s = ctx->solver;
    s->cancel_until(0u);
    ++s->stats_.restarts;
    ++ctx->restart_idx;
    ctx->conflicts_since_restart = 0u;
    ctx->restart_limit = luby(ctx->restart_idx) * static_cast<uint64_t>(s->restart_first_);
    // Periodically probe max activity via relaxed SIMD to keep heap scaling healthy
    float peak = EvsidsHeap::max_activity_simd(s->activity_);
    if (peak > 1e18f) {
        EvsidsHeap::rescale_activities_simd(s->activity_, 1e-18f);
        s->var_inc_ *= 1e-18f;
    }
    [[clang::musttail]] return step_decide(ctx);
}

Status CdclSolver::step_decide(SearchCtx* ctx) {
    CdclSolver* s = ctx->solver;
    Lit next = s->pick_branch_lit();
    if (next == kLitUndef) {
        s->model_.resize(s->num_vars_);
        for (uint32_t v = 0; v < s->num_vars_; ++v) {
            s->model_[v] = s->assigns_[v];
        }
        return Status::Sat;
    }
    ++s->stats_.decisions;
    s->trail_lim_.push(s->trail_.size());
    s->unchecked_enqueue(next, kCRefUndef);
    [[clang::musttail]] return step_propagate(ctx);
}

Status CdclSolver::solve(uint64_t conflict_budget) {
    if (!ok_) return Status::Unsat;

    // Initial unit propagation at level 0
    if (propagate() != kCRefUndef) {
        ok_ = false;
        return Status::Unsat;
    }

    max_learnts_ = clauses_.size() / 3u;
    if (max_learnts_ < 128u) max_learnts_ = 128u;
    learnt_inc_ = 96u;

    SearchCtx ctx;
    ctx.solver = this;
    ctx.conflict_budget = conflict_budget;
    ctx.conflicts_since_restart = 0u;
    ctx.restart_idx = 0u;
    ctx.restart_limit = luby(0u) * static_cast<uint64_t>(restart_first_);
    ctx.confl = kCRefUndef;

    return step_propagate(&ctx);
}

bool CdclSolver::verify_model(const Vec<Vec<Lit>>& orig_cnf) const {
    if (model_.size() != num_vars_) return false;
    for (uint32_t i = 0; i < orig_cnf.size(); ++i) {
        const Vec<Lit>& cl = orig_cnf[i];
        bool sat = false;
        for (uint32_t j = 0; j < cl.size(); ++j) {
            Lit p = cl[j];
            LBool mv = model_[static_cast<uint32_t>(p.var())];
            if (lbool_xor(mv, p.sign()) == LBool::True) {
                sat = true;
                break;
            }
        }
        if (!sat) return false;
    }
    return true;
}

uint64_t CdclSolver::digest_result(Status st) const {
    uint64_t meta[8] = {
        static_cast<uint64_t>(st),
        static_cast<uint64_t>(num_vars_),
        stats_.decisions,
        stats_.propagations,
        stats_.conflicts,
        stats_.learned_clauses,
        stats_.glue_clauses,
        stats_.restarts
    };
    uint64_t h = XXH64(meta, sizeof(meta), 0x517CC1B727220A95ULL);
    if (st == Status::Sat && model_.size() > 0u) {
        h ^= XXH64(model_.data(), model_.size(), h);
    }
    return h;
}

} // namespace sat
