#include "ddr4.h"
#include "glorp_shim.h"

/* ==========================================================================
 * Realistic DDR4 Memory Traffic Trace Generator & Cycle-Accurate Simulation
 *
 * Traces:
 *   0 = Streaming sequential across bank groups (row hits + tCCD_S/tCCD_L)
 *   1 = Strided 2D transpose across all 16 banks (triggers tFAW 4-ACT window)
 *   2 = Pathological bank-conflict hammering (tRAS/tRP/tRC/tRRD_L)
 *   3 = Mixed R/W burst stream (tWTR_S/tWTR_L/tRTW + tRFC refresh stalls)
 * ========================================================================== */
uint64_t ddr4_run_trace(DDR4Ctrl *ctrl, uint32_t trace_kind, uint32_t num_reqs, uint64_t seed) {
    uint64_t rng = seed ^ ((uint64_t)trace_kind << 32);
    uint32_t sent = 0u;
    uint32_t guard = 0u;

    while ((sent < num_reqs || ctrl->q_count > 0u) && guard < 200000u) {
        /* Feed up to 2 requests per cycle when queue has room */
        for (int f = 0; f < 2 && sent < num_reqs && ctrl->q_count < DDR4_QUEUE_CAP; f++) {
            uint8_t  bg = 0u, bank = 0u, is_write = 0u;
            uint16_t row = 0u;
            uint32_t col = 0u;

            if (trace_kind == 0u) {
                /* Streaming sequential: burst across columns in same row, alternating bank groups */
                uint32_t blk = sent >> 3;
                bg = (uint8_t)(sent & 3u);
                bank = (uint8_t)((blk >> 2) & 3u);
                row = (uint16_t)((blk >> 4) & 0x3FFu);
                col = (sent & 7u) * 8u;
                is_write = ((sent & 15u) == 15u) ? 1u : 0u;
            } else if (trace_kind == 1u) {
                /* Strided 2D matrix transpose: rapid distinct-row activates across all banks (tFAW!) */
                bg = (uint8_t)(sent & 3u);
                bank = (uint8_t)((sent >> 2) & 3u);
                row = (uint16_t)(((sent * 17u) ^ (sent >> 4)) & 0x3FFu);
                col = (sent * 16u) & 0x3FFu;
                is_write = (sent & 1u);
            } else if (trace_kind == 2u) {
                /* Bank-conflict pathological: hammers same bank/group with alternating rows */
                bg = (uint8_t)(sent & 1u);
                bank = (uint8_t)((sent >> 4) & 1u);
                row = (uint16_t)(((sent * 31u) & 0xFFu) + 1u);
                col = (sent * 8u) & 0x3FFu;
                is_write = ((sent % 5u) == 0u) ? 1u : 0u;
            } else {
                /* Mixed R/W burst with stochastic address mix */
                uint64_t r = glorp_splitmix64(&rng);
                bg = (uint8_t)(r & 3u);
                bank = (uint8_t)((r >> 2) & 3u);
                row = (uint16_t)((r >> 4) & 7u); /* small row set -> mix of hits & conflicts */
                col = (uint32_t)((r >> 12) & 0x3FFu);
                is_write = (uint8_t)((r >> 24) & 1u);
            }

            if (ddr4_enqueue(ctrl, sent, bg, bank, row, col, is_write)) {
                sent++;
            } else {
                break;
            }
        }

        ddr4_tick(ctrl);
        guard++;
    }

    uint64_t sig = glorp_fnv1a64_init();
    sig = glorp_fnv1a64_u64(sig, ctrl->cycle);
    sig = glorp_fnv1a64_u64(sig, ctrl->total_latency);
    sig = glorp_fnv1a64_u64(sig, ctrl->cmd_trace_hash);
    return sig;
}
