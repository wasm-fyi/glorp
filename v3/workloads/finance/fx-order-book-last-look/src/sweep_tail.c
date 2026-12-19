#include "sweep_tail.h"

/*
 * Tail-call recursive FX ECN top-of-book sweep & last-look hold-window resolver.
 * Mutual tail recursion via __attribute__((musttail)) compiles to Wasm 3.0
 * `return_call` instructions for O(1)-stack multi-rung continuation sweeps.
 */

__attribute__((noinline))
static int32_t resolve_hold_tail(
    const BookRung *rungs,
    int32_t idx,
    int32_t num_rungs,
    LpRiskView *lps,
    int32_t num_lps,
    int32_t is_buy,
    double rem_qty,
    double limit_price,
    double pip_size,
    double mid_at_submit,
    double future_mid_drift_per_ms,
    SweepResult *acc
);

__attribute__((noinline))
static int32_t sweep_rung_tail(
    const BookRung *rungs,
    int32_t idx,
    int32_t num_rungs,
    LpRiskView *lps,
    int32_t num_lps,
    int32_t is_buy,
    double rem_qty,
    double limit_price,
    double pip_size,
    double mid_at_submit,
    double future_mid_drift_per_ms,
    SweepResult *acc
) {
    if (idx >= num_rungs || rem_qty <= 1.0e-6) {
        return acc->fills;
    }

    const BookRung *r = &rungs[idx];
    if (r->avail_qty <= 1.0e-6 || r->lp_id < 0 || r->lp_id >= num_lps) {
        __attribute__((musttail))
        return sweep_rung_tail(
            rungs, idx + 1, num_rungs, lps, num_lps, is_buy, rem_qty,
            limit_price, pip_size, mid_at_submit, future_mid_drift_per_ms, acc);
    }

    /* Check effective limit price constraint */
    if ((is_buy && r->eff_price > limit_price) ||
        (!is_buy && r->eff_price < limit_price)) {
        return acc->fills;
    }

    LpRiskView *lp = &lps[r->lp_id];
    if (lp->credit_remaining <= 1.0e-3) {
        __attribute__((musttail))
        return sweep_rung_tail(
            rungs, idx + 1, num_rungs, lps, num_lps, is_buy, rem_qty,
            limit_price, pip_size, mid_at_submit, future_mid_drift_per_ms, acc);
    }

    __attribute__((musttail))
    return resolve_hold_tail(
        rungs, idx, num_rungs, lps, num_lps, is_buy, rem_qty,
        limit_price, pip_size, mid_at_submit, future_mid_drift_per_ms, acc);
}

__attribute__((noinline))
static int32_t resolve_hold_tail(
    const BookRung *rungs,
    int32_t idx,
    int32_t num_rungs,
    LpRiskView *lps,
    int32_t num_lps,
    int32_t is_buy,
    double rem_qty,
    double limit_price,
    double pip_size,
    double mid_at_submit,
    double future_mid_drift_per_ms,
    SweepResult *acc
) {
    const BookRung *r = &rungs[idx];
    LpRiskView *lp = &lps[r->lp_id];

    double take_qty = rem_qty;
    if (take_qty > r->avail_qty) take_qty = r->avail_qty;
    if (take_qty > lp->credit_remaining) take_qty = lp->credit_remaining;

    double hold_ms = (double)lp->hold_window_us * 0.001;
    double mid_after_hold = mid_at_submit + future_mid_drift_per_ms * hold_ms;
    double adverse_move_pips = is_buy
        ? (mid_after_hold - mid_at_submit) / pip_size
        : (mid_at_submit - mid_after_hold) / pip_size;

    int rejected = 0;
    if (lp->hold_window_us > 0) {
        if (adverse_move_pips > lp->tolerance_pips) {
            rejected = 1;
        } else if (!lp->asymmetric_ll && adverse_move_pips < -lp->tolerance_pips * 1.5) {
            /* Symmetric last look can also reject on extreme favorable moves if configured */
            rejected = 1;
        }
    }

    acc->total_hold_us += (int64_t)lp->hold_window_us;

    if (rejected) {
        acc->rejects += 1;
        /* Exponentially weighted reject rate & skew penalty update */
        lp->reject_ewma = lp->reject_ewma * 0.88 + 0.12;
        lp->skew_penalty_pips = lp->reject_ewma * 1.85 + 0.05 * hold_ms * 0.01;
        __attribute__((musttail))
        return sweep_rung_tail(
            rungs, idx + 1, num_rungs, lps, num_lps, is_buy, rem_qty,
            limit_price, pip_size, mid_at_submit, future_mid_drift_per_ms, acc);
    }

    acc->fills += 1;
    acc->filled_qty += take_qty;
    acc->total_notional += take_qty * r->raw_price;
    lp->credit_remaining -= take_qty;
    lp->reject_ewma = lp->reject_ewma * 0.94;
    lp->skew_penalty_pips = lp->reject_ewma * 1.85;

    double next_rem = rem_qty - take_qty;
    __attribute__((musttail))
    return sweep_rung_tail(
        rungs, idx + 1, num_rungs, lps, num_lps, is_buy, next_rem,
        limit_price, pip_size, mid_at_submit, future_mid_drift_per_ms, acc);
}

SweepResult execute_tail_sweep(
    const BookRung *rungs,
    int32_t num_rungs,
    LpRiskView *lps,
    int32_t num_lps,
    int32_t is_buy,
    double target_qty,
    double limit_price,
    double pip_size,
    double mid_at_submit,
    double future_mid_drift_per_ms
) {
    SweepResult init = {0.0, 0.0, 0, 0, 0};
    (void)sweep_rung_tail(
        rungs, 0, num_rungs, lps, num_lps, is_buy, target_qty,
        limit_price, pip_size, mid_at_submit, future_mid_drift_per_ms, &init);
    return init;
}

int32_t quantize_pip_sat(double val, double scale) {
    double scaled = val * scale;
    if (scaled >= 2147483647.0) return 2147483647;
    if (scaled <= -2147483648.0) return -2147483648;
    return (int32_t)scaled;
}
