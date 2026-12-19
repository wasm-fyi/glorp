#ifndef LIMITER_H
#define LIMITER_H

#include <stdint.h>

enum {
    CB_CLOSED    = 0,
    CB_OPEN      = 1,
    CB_HALF_OPEN = 2
};

typedef struct {
    double limit;
    double min_limit;
    double max_limit;
    double min_rtt_us;
    double short_rtt_us;
    double long_rtt_us;
    double err_ewma;
    double queue_depth_est;
    int32_t inflight;
    int32_t cb_state;
    int32_t consec_fail;
    int32_t consec_succ;
    int32_t cooldown_rem;
    int32_t half_open_probes;
    uint32_t sample_count;
    uint32_t admitted_cnt;
    uint32_t rejected_cnt;
    uint32_t trip_cnt;
} AdaptiveLimiter;

__attribute__((import_module("lim"), import_name("limiter_admit_check")))
int32_t limiter_admit_check(int32_t cb_state, int32_t inflight, double limit_f,
                            int32_t cooldown_rem, int32_t half_open_probes);

__attribute__((import_module("lim"), import_name("limiter_clamp_i32")))
int32_t limiter_clamp_i32(int32_t val, int32_t lo, int32_t hi);

void limiter_init(AdaptiveLimiter *lim);
int32_t limiter_step_request(AdaptiveLimiter *lim, double observed_rtt_us,
                             int32_t inflight_delta, int32_t is_error);

#endif
