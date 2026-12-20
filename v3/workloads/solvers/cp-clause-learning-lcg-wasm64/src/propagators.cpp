#include "propagators.hpp"
#include <wasm_simd128.h>

namespace lcg {

/* =========================================================================
 * 1. LinearLePropagator: sum_i (a_i * x_i) <= rhs with bound-lifted LCG
 * ========================================================================= */

bool LinearLePropagator::propagate(LcgSolver &s) {
    const uint32_t n = vars.size();
    int64_t min_lhs = 0;
    for (uint32_t i = 0; i < n; i++) {
        int64_t a = coeffs[i];
        int64_t b = (a > 0) ? s.lb(vars[i]) : s.ub(vars[i]);
        min_lhs += a * b;
    }

    if (min_lhs > rhs) {
        Vec<Lit> confl;
        explain(s, LIT_FALSE, Reason::lazy(id, 0, 0, 0), s.current_trail_size(), confl);
        s.trigger_conflict(confl);
        return false;
    }

    int64_t slack = rhs - min_lhs;
    for (uint32_t i = 0; i < n; i++) {
        int64_t a = coeffs[i];
        uint16_t iv = vars[i];
        if (a > 0) {
            int64_t max_inc = slack / a;
            int64_t new_ub64 = static_cast<int64_t>(s.lb(iv)) + max_inc;
            if (new_ub64 < s.ub(iv)) {
                int32_t new_ub = static_cast<int32_t>(new_ub64);
                if (!s.set_ub(iv, new_ub, Reason::lazy(id, 1u, i, new_ub))) {
                    return false;
                }
            }
        } else if (a < 0) {
            int64_t na = -a;
            int64_t max_dec = slack / na;
            int64_t new_lb64 = static_cast<int64_t>(s.ub(iv)) - max_dec;
            if (new_lb64 > s.lb(iv)) {
                int32_t new_lb = static_cast<int32_t>(new_lb64);
                if (!s.set_lb(iv, new_lb, Reason::lazy(id, 2u, i, new_lb))) {
                    return false;
                }
            }
        }
    }
    return true;
}

void LinearLePropagator::explain(LcgSolver &s, Lit implied, const Reason &reason,
                                 uint32_t pos_limit, Vec<Lit> &out_clause) {
    out_clause.clear();
    if (implied != LIT_FALSE) {
        out_clause.push(implied);
    }

    const uint32_t n = vars.size();
    const uint8_t tag = reason.tag;
    const uint32_t target_idx = reason.data0;
    const int32_t bound_val = reason.data1;

    /* Compute tightest valid bounds strictly before pos_limit to guarantee acyclic explanations */
    int64_t sum_min = 0;
    Vec<int32_t> ante_b;
    ante_b.resize(n, 0);

    for (uint32_t j = 0; j < n; j++) {
        if (tag != 0 && j == target_idx) continue;
        int64_t a = coeffs[j];
        int32_t b = (a > 0) ? s.lb_before(vars[j], pos_limit) : s.ub_before(vars[j], pos_limit);
        ante_b[j] = b;
        sum_min += a * static_cast<int64_t>(b);
    }

    /* Compute available slack for bound lifting (relaxation makes learned clauses stronger!) */
    int64_t violation = sum_min - rhs;
    if (tag == 1u) {
        /* Implied x_i <= bound_val because x_i >= bound_val + 1 violates sum <= rhs */
        violation += static_cast<int64_t>(coeffs[target_idx]) * static_cast<int64_t>(bound_val + 1);
    } else if (tag == 2u) {
        /* Implied x_i >= bound_val because x_i <= bound_val - 1 violates sum <= rhs */
        violation += static_cast<int64_t>(coeffs[target_idx]) * static_cast<int64_t>(bound_val - 1);
    }
    int64_t lift_slack = (violation > 1) ? (violation - 1) : 0;

    for (uint32_t j = 0; j < n; j++) {
        if (tag != 0 && j == target_idx) continue;
        int64_t a = coeffs[j];
        uint16_t iv = vars[j];
        const IntVarData &d = s.ivar(iv);
        int32_t b = ante_b[j];
        if (a > 0) {
            if (lift_slack > 0 && b > d.min_val) {
                int64_t relax = min_val(lift_slack / a, static_cast<int64_t>(b - d.min_val));
                int32_t lifted = b - static_cast<int32_t>(relax);
                if (lifted == d.min_val || s.lit_true_before(s.ge_lit(iv, lifted), pos_limit)) {
                    b = lifted;
                    lift_slack -= relax * a;
                }
            }
            if (b > d.min_val) {
                out_clause.push(~s.ge_lit(iv, b));
            }
        } else if (a < 0) {
            int64_t na = -a;
            if (lift_slack > 0 && b < d.max_val) {
                int64_t relax = min_val(lift_slack / na, static_cast<int64_t>(d.max_val - b));
                int32_t lifted = b + static_cast<int32_t>(relax);
                if (lifted == d.max_val || s.lit_true_before(s.le_lit(iv, lifted), pos_limit)) {
                    b = lifted;
                    lift_slack -= relax * na;
                }
            }
            if (b < d.max_val) {
                out_clause.push(~s.le_lit(iv, b));
            }
        }
    }
}

/* =========================================================================
 * 2. ReifiedDiffPropagator: (b == b_pol) -> (x + offset <= y)
 * ========================================================================= */

bool ReifiedDiffPropagator::propagate(LcgSolver &s) {
    Lit b_true = b_pol ? s.ge_lit(b_iv, 1) : s.le_lit(b_iv, 0);
    if (s.is_false(b_true)) return true;

    int32_t xlb = s.lb(x_iv);
    int32_t yub = s.ub(y_iv);

    if (s.is_true(b_true)) {
        /* Active: enforce y >= xlb + offset and x <= yub - offset */
        if (xlb + offset > s.lb(y_iv)) {
            if (!s.set_lb(y_iv, xlb + offset, Reason::lazy(id, 1u, 0, xlb))) {
                return false;
            }
        }
        if (yub - offset < s.ub(x_iv)) {
            if (!s.set_ub(x_iv, yub - offset, Reason::lazy(id, 2u, 0, yub))) {
                return false;
            }
        }
    } else if (xlb + offset > yub) {
        /* Contrapositive: x + offset <= y is impossible => force ~b_true! */
        if (!s.enqueue_lit(~b_true, Reason::lazy(id, 3u, static_cast<uint32_t>(xlb), yub))) {
            return false;
        }
    }
    return true;
}

void ReifiedDiffPropagator::explain(LcgSolver &s, Lit implied, const Reason &reason,
                                    uint32_t pos_limit, Vec<Lit> &out_clause) {
    out_clause.clear();
    if (implied != LIT_FALSE) out_clause.push(implied);
    Lit b_true = b_pol ? s.ge_lit(b_iv, 1) : s.le_lit(b_iv, 0);

    if (reason.tag == 1u) {
        /* b_true /\ [x >= xlb] -> [y >= xlb + offset] */
        int32_t xlb = reason.data1;
        out_clause.push(~b_true);
        if (xlb > s.ivar(x_iv).min_val) {
            out_clause.push(~s.ge_lit(x_iv, xlb));
        }
    } else if (reason.tag == 2u) {
        /* b_true /\ [y <= yub] -> [x <= yub - offset] */
        int32_t yub = reason.data1;
        out_clause.push(~b_true);
        if (yub < s.ivar(y_iv).max_val) {
            out_clause.push(~s.le_lit(y_iv, yub));
        }
    } else {
        /* [x >= xlb] /\ [y <= yub] -> ~b_true (with xlb + offset > yub) */
        int32_t xlb = s.lb_before(x_iv, pos_limit);
        int32_t yub = s.ub_before(y_iv, pos_limit);
        if (xlb > s.ivar(x_iv).min_val) out_clause.push(~s.ge_lit(x_iv, xlb));
        if (yub < s.ivar(y_iv).max_val) out_clause.push(~s.le_lit(y_iv, yub));
    }
}

/* =========================================================================
 * 3. AllDifferentPropagator: value elimination + Hall-interval bounds
 * ========================================================================= */

bool AllDifferentPropagator::propagate(LcgSolver &s) {
    const uint32_t n = vars.size();

    /* Phase A: Value elimination whenever any variable x_i is fixed to value v */
    for (uint32_t i = 0; i < n; i++) {
        uint16_t xi = vars[i];
        if (!s.is_fixed(xi)) continue;
        int32_t v = s.val(xi);
        for (uint32_t j = 0; j < n; j++) {
            if (i == j) continue;
            uint16_t xj = vars[j];
            if (v < s.lb(xj) || v > s.ub(xj)) continue;
            if (!s.remove_val(xj, v, Reason::lazy(id, 1u, i, v))) {
                return false;
            }
        }
    }

    /* Phase B: Hall-interval detection on variable [lb, ub] intervals.
     * If k variables all satisfy lb_m >= lo and ub_m <= hi where (hi - lo + 1) == k,
     * then any other variable cannot take any value in [lo, hi] (if its lb >= lo, push lb > hi;
     * if its ub <= hi, push ub < lo). If k > (hi - lo + 1), immediate Hall overload conflict!
     */
    for (uint32_t a = 0; a < n; a++) {
        int32_t lo = s.lb(vars[a]);
        for (uint32_t b = 0; b < n; b++) {
            int32_t hi = s.ub(vars[b]);
            if (hi < lo) continue;
            int32_t width = hi - lo + 1;
            if (width >= static_cast<int32_t>(n)) continue;

            int32_t inside = 0;
            for (uint32_t k = 0; k < n; k++) {
                if (s.lb(vars[k]) >= lo && s.ub(vars[k]) <= hi) {
                    inside++;
                }
            }
            if (inside > width) {
                /* Hall overload conflict! Pack (lo, hi) in reason and explain */
                uint32_t packed = (static_cast<uint32_t>(lo & 0xffff) << 16) |
                                  static_cast<uint32_t>(hi & 0xffff);
                Vec<Lit> confl;
                explain(s, LIT_FALSE, Reason::lazy(id, 2u, packed, 0), s.current_trail_size(), confl);
                s.trigger_conflict(confl);
                return false;
            }
            if (inside == width && width >= 2) {
                uint32_t packed = (static_cast<uint32_t>(lo & 0xffff) << 16) |
                                  static_cast<uint32_t>(hi & 0xffff);
                for (uint32_t k = 0; k < n; k++) {
                    uint16_t xk = vars[k];
                    int32_t klb = s.lb(xk);
                    int32_t kub = s.ub(xk);
                    if (klb >= lo && kub <= hi) continue; /* inside Hall set */
                    if (klb >= lo && klb <= hi) {
                        if (!s.set_lb(xk, hi + 1, Reason::lazy(id, 3u, packed, static_cast<int32_t>(k)))) {
                            return false;
                        }
                    } else if (kub >= lo && kub <= hi) {
                        if (!s.set_ub(xk, lo - 1, Reason::lazy(id, 4u, packed, static_cast<int32_t>(k)))) {
                            return false;
                        }
                    }
                }
            }
        }
    }
    return true;
}

void AllDifferentPropagator::explain(LcgSolver &s, Lit implied, const Reason &reason,
                                     uint32_t pos_limit, Vec<Lit> &out_clause) {
    out_clause.clear();
    if (implied != LIT_FALSE) out_clause.push(implied);

    if (reason.tag == 1u) {
        /* x_src == v -> x_dst != v (i.e. x_src >= v /\ x_src <= v) */
        uint16_t x_src = vars[reason.data0];
        int32_t v = reason.data1;
        const IntVarData &d = s.ivar(x_src);
        if (v > d.min_val) out_clause.push(~s.ge_lit(x_src, v));
        if (v < d.max_val) out_clause.push(~s.le_lit(x_src, v));
        return;
    }

    /* Hall interval explanation: unpack (lo, hi) */
    int32_t lo = static_cast<int16_t>(reason.data0 >> 16);
    int32_t hi = static_cast<int16_t>(reason.data0 & 0xffffu);
    int32_t target_k = reason.data1;

    for (uint32_t k = 0; k < vars.size(); k++) {
        if ((reason.tag == 3u || reason.tag == 4u) && static_cast<int32_t>(k) == target_k) {
            continue;
        }
        uint16_t xk = vars[k];
        int32_t klb = s.lb_before(xk, pos_limit);
        int32_t kub = s.ub_before(xk, pos_limit);
        if (klb >= lo && kub <= hi) {
            const IntVarData &d = s.ivar(xk);
            if (lo > d.min_val) out_clause.push(~s.ge_lit(xk, lo));
            if (hi < d.max_val) out_clause.push(~s.le_lit(xk, hi));
        }
    }
    if (reason.tag == 3u) {
        /* Target variable had lb >= lo, so [x_target >= lo] /\ Hall([lo,hi]) -> [x_target >= hi + 1] */
        uint16_t xt = vars[static_cast<uint32_t>(target_k)];
        if (lo > s.ivar(xt).min_val) out_clause.push(~s.ge_lit(xt, lo));
    } else if (reason.tag == 4u) {
        /* Target variable had ub <= hi, so [x_target <= hi] /\ Hall([lo,hi]) -> [x_target <= lo - 1] */
        uint16_t xt = vars[static_cast<uint32_t>(target_k)];
        if (hi < s.ivar(xt).max_val) out_clause.push(~s.le_lit(xt, hi));
    }
}

/* =========================================================================
 * 4. CumulativePropagator (SIMD128 Time-Tabling + Lazy Time-Point Explanations)
 * ========================================================================= */

CumulativePropagator::CumulativePropagator(const Vec<uint16_t> &starts,
                                           const Vec<int32_t> &durs,
                                           const Vec<int32_t> &dems,
                                           int32_t cap,
                                           int32_t hor)
    : start_vars(starts), durations(durs), demands(dems), capacity(cap), horizon(hor) {
    uint32_t padded = (static_cast<uint32_t>(hor) + 3u) & ~3u;
    profile.resize(padded, 0);
}

bool CumulativePropagator::propagate(LcgSolver &s) {
    const uint32_t n = start_vars.size();
    const uint32_t plen = profile.size();
    int32_t *prof = profile.data();

    /* Zero profile using SIMD128 */
    v128_t vzero = wasm_i32x4_splat(0);
    for (uint32_t t = 0; t < plen; t += 4u) {
        wasm_v128_store(prof + t, vzero);
    }

    /* Accumulate compulsory parts [lst_i, ect_i) using SIMD128 4-slot vector additions */
    bool any_compulsory = false;
    for (uint32_t i = 0; i < n; i++) {
        int32_t lst = s.ub(start_vars[i]);
        int32_t ect = s.lb(start_vars[i]) + durations[i];
        if (lst < ect) {
            any_compulsory = true;
            int32_t t0 = max_val(0, lst);
            int32_t t1 = min_val(horizon, ect);
            int32_t r = demands[i];
            v128_t vr = wasm_i32x4_splat(r);
            int32_t t = t0;
            while (t < t1 && (t & 3) != 0) {
                prof[t++] += r;
            }
            while (t + 4 <= t1) {
                v128_t cur = wasm_v128_load(prof + t);
                wasm_v128_store(prof + t, wasm_i32x4_add(cur, vr));
                t += 4;
            }
            while (t < t1) {
                prof[t++] += r;
            }
        }
    }
    if (!any_compulsory) return true;

    /* SIMD128 scan for capacity overload: prof[t] > capacity */
    v128_t vcap = wasm_i32x4_splat(capacity);
    for (uint32_t t = 0; t < static_cast<uint32_t>(horizon); t += 4u) {
        v128_t cur = wasm_v128_load(prof + t);
        if (wasm_v128_any_true(wasm_i32x4_gt(cur, vcap))) {
            for (uint32_t k = 0; k < 4u && t + k < static_cast<uint32_t>(horizon); k++) {
                if (prof[t + k] > capacity) {
                    Vec<Lit> confl;
                    explain(s, LIT_FALSE,
                            Reason::lazy(id, 0u, 0u, static_cast<int32_t>(t + k)),
                            s.current_trail_size(), confl);
                    s.trigger_conflict(confl);
                    return false;
                }
            }
        }
    }

    /* Filter non-compulsory portions of every task against compulsory-part profile */
    for (uint32_t i = 0; i < n; i++) {
        uint16_t si = start_vars[i];
        int32_t dur = durations[i];
        int32_t dem = demands[i];
        int32_t est = s.lb(si);
        int32_t lst = s.ub(si);
        int32_t ect = est + dur;
        int32_t lct = lst + dur;
        int32_t limit = capacity - dem;

        /* Tighten lower bound: scan t in [est, min(ect, lst)) */
        int32_t check_end = min_val(ect, lst);
        check_end = min_val(check_end, horizon);
        for (int32_t t = max_val(0, est); t < check_end; t++) {
            if (prof[t] > limit) {
                /* Task i cannot execute at time t => since s_i >= est > t - dur, must push s_i >= t + 1! */
                if (!s.set_lb(si, t + 1, Reason::lazy(id, 1u, i, t))) {
                    return false;
                }
                est = s.lb(si);
                ect = est + dur;
                check_end = min_val(min_val(ect, lst), horizon);
            }
        }

        /* Tighten upper bound: scan backward from min(lct, horizon) - 1 down to max(lst, ect) */
        int32_t check_start = max_val(lst, ect);
        for (int32_t t = min_val(lct, horizon) - 1; t >= check_start; t--) {
            if (prof[t] > limit) {
                /* Task i cannot execute at time t => since s_i <= lst <= t, must push s_i <= t - dur! */
                if (!s.set_ub(si, t - dur, Reason::lazy(id, 2u, i, t))) {
                    return false;
                }
                lst = s.ub(si);
                lct = lst + dur;
                check_start = max_val(lst, ect);
                if (t > lct) t = lct;
            }
        }
    }
    return true;
}

void CumulativePropagator::explain(LcgSolver &s, Lit implied, const Reason &reason,
                                   uint32_t pos_limit, Vec<Lit> &out_clause) {
    out_clause.clear();
    if (implied != LIT_FALSE) out_clause.push(implied);

    const uint8_t tag = reason.tag;
    const uint32_t target_i = reason.data0;
    const int32_t t = reason.data1;

    /* Need compulsory tasks at time t whose total demand exceeds threshold */
    int32_t threshold = (tag == 0u) ? capacity : (capacity - demands[target_i]);
    int32_t acc_dem = 0;

    for (uint32_t j = 0; j < start_vars.size(); j++) {
        if (tag != 0u && j == target_i) continue;
        uint16_t sj = start_vars[j];
        int32_t lb_j = s.lb_before(sj, pos_limit);
        int32_t ub_j = s.ub_before(sj, pos_limit);
        int32_t dj = durations[j];
        /* Task j is compulsory at time t iff ub_j <= t AND lb_j + dj > t (i.e. lb_j >= t - dj + 1) */
        if (ub_j <= t && lb_j >= t - dj + 1) {
            const IntVarData &d = s.ivar(sj);
            int32_t need_lb = t - dj + 1;
            if (need_lb > d.min_val) {
                out_clause.push(~s.ge_lit(sj, need_lb));
            }
            if (t < d.max_val) {
                out_clause.push(~s.le_lit(sj, t));
            }
            acc_dem += demands[j];
            if (acc_dem > threshold) break; /* minimal subset sufficient to prove overload! */
        }
    }

    if (tag == 1u) {
        /* Also needed: task i couldn't finish before t+1, i.e. s_i >= t - dur_i + 1 */
        uint16_t si = start_vars[target_i];
        int32_t need_lb = t - durations[target_i] + 1;
        if (need_lb > s.ivar(si).min_val) {
            out_clause.push(~s.ge_lit(si, need_lb));
        }
    } else if (tag == 2u) {
        /* Also needed: task i couldn't start after t, i.e. s_i <= t */
        uint16_t si = start_vars[target_i];
        if (t < s.ivar(si).max_val) {
            out_clause.push(~s.le_lit(si, t));
        }
    }
}

/* =========================================================================
 * 5. ElementPropagator: y == table[idx]
 * ========================================================================= */

bool ElementPropagator::propagate(LcgSolver &s) {
    int32_t ilb = s.lb(idx_iv);
    int32_t iub = s.ub(idx_iv);
    int32_t ylb = s.lb(y_iv);
    int32_t yub = s.ub(y_iv);

    int32_t min_y = 0x7fffffff;
    int32_t max_y = -0x7fffffff;

    for (int32_t k = ilb; k <= iub; k++) {
        if (k < 0 || k >= static_cast<int32_t>(table.size())) continue;
        Lit eqk = s.eq_lit(idx_iv, k);
        if (eqk.valid() && s.is_false(eqk)) continue;

        int32_t tv = table[static_cast<uint32_t>(k)];
        if (tv < ylb || tv > yub) {
            /* Table entry falls outside y's current domain => prune idx != k */
            uint8_t tag = (tv < ylb) ? 1u : 2u;
            int32_t bound_ref = (tv < ylb) ? ylb : yub;
            if (!s.remove_val(idx_iv, k, Reason::lazy(id, tag, static_cast<uint32_t>(k), bound_ref))) {
                return false;
            }
            continue;
        }
        if (tv < min_y) min_y = tv;
        if (tv > max_y) max_y = tv;
    }

    if (min_y > max_y) {
        /* No valid index supports any value in y's domain -> domain wipeout */
        Vec<Lit> confl;
        explain(s, LIT_FALSE, Reason::lazy(id, 3u, 0u, ylb), s.current_trail_size(), confl);
        s.trigger_conflict(confl);
        return false;
    }

    if (min_y > ylb) {
        if (!s.set_lb(y_iv, min_y, Reason::lazy(id, 3u, 0u, min_y))) {
            return false;
        }
    }
    if (max_y < yub) {
        if (!s.set_ub(y_iv, max_y, Reason::lazy(id, 4u, 0u, max_y))) {
            return false;
        }
    }
    return true;
}

void ElementPropagator::explain(LcgSolver &s, Lit implied, const Reason &reason,
                                uint32_t pos_limit, Vec<Lit> &out_clause) {
    out_clause.clear();
    if (implied != LIT_FALSE) out_clause.push(implied);

    if (reason.tag == 1u) {
        /* [y >= ylb] -> [idx != k] (since table[k] < ylb) */
        int32_t k = static_cast<int32_t>(reason.data0);
        int32_t need_ylb = table[static_cast<uint32_t>(k)] + 1;
        if (need_ylb > s.ivar(y_iv).min_val) {
            out_clause.push(~s.ge_lit(y_iv, need_ylb));
        }
    } else if (reason.tag == 2u) {
        /* [y <= yub] -> [idx != k] (since table[k] > yub) */
        int32_t k = static_cast<int32_t>(reason.data0);
        int32_t need_yub = table[static_cast<uint32_t>(k)] - 1;
        if (need_yub < s.ivar(y_iv).max_val) {
            out_clause.push(~s.le_lit(y_iv, need_yub));
        }
    } else if (reason.tag == 3u) {
        /* Every index k with table[k] < min_y was ruled out -> y >= min_y */
        int32_t thresh = reason.data1;
        const IntVarData &d = s.ivar(idx_iv);
        for (int32_t k = d.min_val; k <= d.max_val; k++) {
            if (implied == LIT_FALSE || table[static_cast<uint32_t>(k)] < thresh) {
                Lit eqk = s.eq_lit(idx_iv, k);
                if (eqk.valid() && s.lit_true_before(~eqk, pos_limit)) {
                    out_clause.push(eqk);
                }
            }
        }
        if (implied == LIT_FALSE) {
            int32_t ylb = s.lb_before(y_iv, pos_limit);
            int32_t yub = s.ub_before(y_iv, pos_limit);
            if (ylb > s.ivar(y_iv).min_val) out_clause.push(~s.ge_lit(y_iv, ylb));
            if (yub < s.ivar(y_iv).max_val) out_clause.push(~s.le_lit(y_iv, yub));
        }
    } else if (reason.tag == 4u) {
        /* Every index k with table[k] > max_y was ruled out -> y <= max_y */
        int32_t thresh = reason.data1;
        const IntVarData &d = s.ivar(idx_iv);
        for (int32_t k = d.min_val; k <= d.max_val; k++) {
            if (table[static_cast<uint32_t>(k)] > thresh) {
                Lit eqk = s.eq_lit(idx_iv, k);
                if (eqk.valid() && s.lit_true_before(~eqk, pos_limit)) {
                    out_clause.push(eqk);
                }
            }
        }
    }
}

/* =========================================================================
 * Helper Constraint Posting Functions
 * ========================================================================= */

uint16_t post_linear_le(LcgSolver &s, const Vec<uint16_t> &vars, const Vec<int32_t> &coeffs, int64_t rhs) {
    auto *p = new LinearLePropagator(vars, coeffs, rhs);
    uint16_t pid = s.add_propagator(p);
    for (uint32_t i = 0; i < vars.size(); i++) {
        s.subscribe_bounds(vars[i], pid);
    }
    return pid;
}

uint16_t post_precedence(LcgSolver &s, uint16_t x, int32_t offset, uint16_t y) {
    /* x - y <= -offset */
    Vec<uint16_t> v; v.push(x); v.push(y);
    Vec<int32_t> c; c.push(1); c.push(-1);
    return post_linear_le(s, v, c, -static_cast<int64_t>(offset));
}

uint16_t post_disjunctive(LcgSolver &s, uint16_t x, int32_t dur_x, uint16_t y, int32_t dur_y) {
    uint16_t b = s.new_int_var(0, 1, false);
    auto *p1 = new ReifiedDiffPropagator(b, true, x, y, dur_x);
    uint16_t id1 = s.add_propagator(p1);
    s.subscribe_bounds(b, id1);
    s.subscribe_bounds(x, id1);
    s.subscribe_bounds(y, id1);

    auto *p2 = new ReifiedDiffPropagator(b, false, y, x, dur_y);
    uint16_t id2 = s.add_propagator(p2);
    s.subscribe_bounds(b, id2);
    s.subscribe_bounds(x, id2);
    s.subscribe_bounds(y, id2);
    return b;
}

uint16_t post_all_different(LcgSolver &s, const Vec<uint16_t> &vars) {
    auto *p = new AllDifferentPropagator(vars);
    uint16_t pid = s.add_propagator(p);
    for (uint32_t i = 0; i < vars.size(); i++) {
        s.ensure_direct_encoded(vars[i]);
        s.subscribe_bounds(vars[i], pid);
        s.subscribe_holes(vars[i], pid);
    }
    return pid;
}

uint16_t post_cumulative(LcgSolver &s, const Vec<uint16_t> &starts, const Vec<int32_t> &durs,
                         const Vec<int32_t> &dems, int32_t cap, int32_t horizon) {
    auto *p = new CumulativePropagator(starts, durs, dems, cap, horizon);
    uint16_t pid = s.add_propagator(p);
    for (uint32_t i = 0; i < starts.size(); i++) {
        s.subscribe_bounds(starts[i], pid);
    }
    return pid;
}

uint16_t post_element(LcgSolver &s, uint16_t idx, uint16_t y, const Vec<int32_t> &table) {
    s.ensure_direct_encoded(idx);
    auto *p = new ElementPropagator(idx, y, table);
    uint16_t pid = s.add_propagator(p);
    s.subscribe_bounds(idx, pid);
    s.subscribe_holes(idx, pid);
    s.subscribe_bounds(y, pid);
    return pid;
}

} // namespace lcg
