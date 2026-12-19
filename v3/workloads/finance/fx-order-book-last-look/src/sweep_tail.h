#ifndef SWEEP_TAIL_H
#define SWEEP_TAIL_H

#include <stdint.h>

typedef struct {
    int32_t lp_id;
    int32_t rung_idx;
    double raw_price;
    double eff_price;
    double avail_qty;
    uint64_t quote_ts_us;
} BookRung;

typedef struct {
    int32_t lp_id;
    uint64_t hold_window_us;
    double tolerance_pips;
    double reject_ewma;
    double skew_penalty_pips;
    double credit_remaining;
    uint8_t asymmetric_ll;
    uint8_t pad[7];
} LpRiskView;

typedef struct {
    double filled_qty;
    double total_notional;
    int64_t total_hold_us;
    int32_t fills;
    int32_t rejects;
} SweepResult;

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
);

int32_t quantize_pip_sat(double val, double scale);

#endif
