#include "limiter.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    AdaptiveLimiter *lim = (AdaptiveLimiter *)glorp_malloc(sizeof(AdaptiveLimiter));
    limiter_init(lim);

    uint64_t rng = 0x41494d4456454741ULL;
    uint64_t acc = glorp_fnv1a64_init();

    /* 4,096-event edge traffic trace across 4 regimes:
     * 0..1023:   healthy baseline
     * 1024..2047: flash-crowd latency inflation (Little's Law queue buildup)
     * 2048..3071: upstream brownout (503 bursts tripping Circuit Breaker)
     * 3072..4095: recovery and steady probe */
    for (uint32_t i = 0; i < 4096u; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        double rtt_us = 12000.0 + (double)(r % 4500u);
        int32_t delta = (int32_t)((r >> 16) % 7u) - 3;
        int32_t is_err = 0;

        uint32_t phase = i >> 10;
        if (phase == 1u) {
            rtt_us = 28000.0 + (double)((r >> 8) % 35000u);
            delta += 2;
            is_err = ((r % 25u) == 0u);
        } else if (phase == 2u) {
            rtt_us = 65000.0 + (double)((r >> 8) % 90000u);
            is_err = ((r % 2u) == 0u);
        } else if (phase == 3u) {
            rtt_us = 13500.0 + (double)((r >> 8) % 6000u);
            delta -= 1;
            is_err = ((r % 100u) == 0u);
        }

        int32_t adm = limiter_step_request(lim, rtt_us, delta, is_err);

        uint64_t q_lim = (uint64_t)(lim->limit * 100.0);
        uint64_t q_qd  = (uint64_t)(lim->queue_depth_est * 100.0);
        acc = glorp_fnv1a64_u64(acc, (q_lim << 32) | (q_qd << 8) | ((uint64_t)lim->cb_state << 4) | (uint64_t)adm);
    }

    acc = glorp_fnv1a64_u64(acc, ((uint64_t)lim->admitted_cnt << 32) | lim->rejected_cnt);
    acc = glorp_fnv1a64_u64(acc, ((uint64_t)lim->trip_cnt << 32) | (uint64_t)(lim->min_rtt_us));
    return acc;
}
