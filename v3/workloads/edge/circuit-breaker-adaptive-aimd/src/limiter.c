#include "limiter.h"
#include <math.h>

void limiter_init(AdaptiveLimiter *lim) {
    lim->limit = 32.0;
    lim->min_limit = 4.0;
    lim->max_limit = 256.0;
    lim->min_rtt_us = 12000.0;
    lim->short_rtt_us = 12000.0;
    lim->long_rtt_us = 12000.0;
    lim->err_ewma = 0.0;
    lim->queue_depth_est = 0.0;
    lim->inflight = 12;
    lim->cb_state = CB_CLOSED;
    lim->consec_fail = 0;
    lim->consec_succ = 0;
    lim->cooldown_rem = 0;
    lim->half_open_probes = 0;
    lim->sample_count = 0;
    lim->admitted_cnt = 0;
    lim->rejected_cnt = 0;
    lim->trip_cnt = 0;
}

int32_t limiter_step_request(AdaptiveLimiter *lim, double observed_rtt_us,
                             int32_t inflight_delta, int32_t is_error) {
    lim->sample_count++;
    lim->inflight = limiter_clamp_i32(lim->inflight + inflight_delta, 1, 512);

    if (lim->cb_state == CB_OPEN && lim->cooldown_rem > 0) {
        lim->cooldown_rem--;
    }

    int32_t packed = limiter_admit_check(lim->cb_state, lim->inflight, lim->limit,
                                         lim->cooldown_rem, lim->half_open_probes);
    int32_t admitted = (packed >> 8) & 1;
    int32_t next_state = packed & 0xFF;

    if (next_state != lim->cb_state) {
        lim->cb_state = next_state;
        if (next_state == CB_HALF_OPEN) {
            lim->half_open_probes = 0;
            lim->consec_succ = 0;
        }
    }

    if (!admitted) {
        lim->rejected_cnt++;
        return 0;
    }

    lim->admitted_cnt++;
    if (lim->cb_state == CB_HALF_OPEN) {
        lim->half_open_probes++;
    }

    /* Update error EWMA & Circuit Breaker FSM */
    lim->err_ewma = 0.90 * lim->err_ewma + 0.10 * (is_error ? 1.0 : 0.0);
    if (is_error) {
        lim->consec_fail++;
        lim->consec_succ = 0;
        /* AIMD multiplicative backoff on timeout / 503 */
        lim->limit *= 0.80;
        if (lim->limit < lim->min_limit) lim->limit = lim->min_limit;

        if ((lim->cb_state == CB_CLOSED && (lim->consec_fail >= 8 || lim->err_ewma > 0.35)) ||
            lim->cb_state == CB_HALF_OPEN) {
            lim->cb_state = CB_OPEN;
            lim->cooldown_rem = 24;
            lim->trip_cnt++;
        }
        return 1;
    }

    lim->consec_fail = 0;
    lim->consec_succ++;
    if (lim->cb_state == CB_HALF_OPEN && lim->consec_succ >= 4) {
        lim->cb_state = CB_CLOSED;
        lim->err_ewma *= 0.25;
    }

    /* Periodic minRTT baseline decay every 256 samples */
    if ((lim->sample_count & 255u) == 0u) {
        lim->min_rtt_us = lim->min_rtt_us * 0.85 + observed_rtt_us * 0.15;
    }
    if (observed_rtt_us < lim->min_rtt_us) {
        lim->min_rtt_us = observed_rtt_us;
    }

    /* Short (fast) and Long (baseline) RTT EWMAs for Gradient2 */
    lim->short_rtt_us = 0.80 * lim->short_rtt_us + 0.20 * observed_rtt_us;
    lim->long_rtt_us  = 0.98 * lim->long_rtt_us  + 0.02 * observed_rtt_us;

    /* Little's Law queue depth estimate: Q = inflight * (1 - minRTT / rtt) */
    double ratio = lim->min_rtt_us / (observed_rtt_us > 1.0 ? observed_rtt_us : 1.0);
    if (ratio > 1.0) ratio = 1.0;
    double q_est = (double)lim->inflight * (1.0 - ratio);
    lim->queue_depth_est = q_est;

    /* Vegas dynamic alpha / beta scaled by sqrt(limit) */
    double probe_scale = sqrt(lim->limit) * 0.45;
    double alpha = 1.5 + probe_scale;
    double beta  = 4.5 + probe_scale * 1.5;

    /* Gradient2 drift factor */
    double grad = lim->long_rtt_us / (lim->short_rtt_us > 1.0 ? lim->short_rtt_us : 1.0);
    if (grad > 1.0) grad = 1.0;
    if (grad < 0.55) grad = 0.55;

    double new_limit = lim->limit;
    if (q_est < alpha) {
        /* Additive increase */
        new_limit = new_limit + 1.0;
    } else if (q_est > beta) {
        /* Vegas + Gradient2 smooth reduction */
        new_limit = new_limit * grad - 0.75;
    } else {
        /* Maintain near Gradient2 equilibrium */
        new_limit = new_limit * (0.5 + 0.5 * grad) + 0.25;
    }

    if (new_limit < lim->min_limit) new_limit = lim->min_limit;
    if (new_limit > lim->max_limit) new_limit = lim->max_limit;
    lim->limit = new_limit;

    return 1;
}
