#include "ddr4.h"
#include "glorp_shim.h"
#include "xxhash.h"

/* Extended-const static sentinel pointer */
static uint8_t s_ddr4_sentinel[64];
static uint8_t * const s_ddr4_sentinel_ptr = s_ddr4_sentinel + 20;

/* DDR4-2400 and DDR4-3200 timing profiles (in memory clock cycles) */
static const DDR4Timing g_ddr4_profiles[2] = {
    /* DDR4-2400 */
    {
        .tRCD = 16u, .tRP = 16u, .tCL = 16u, .tCWL = 12u, .tBL = 4u,
        .tRAS = 36u, .tRC = 52u, .tRTP = 9u, .tWR = 18u,
        .tCCD_S = 4u, .tCCD_L = 6u, .tRRD_S = 4u, .tRRD_L = 6u,
        .tFAW = 24u, .tWTR_S = 3u, .tWTR_L = 9u, .tRTW = 10u,
        .tREFI = 380u, .tRFC = 88u
    },
    /* DDR4-3200 */
    {
        .tRCD = 22u, .tRP = 22u, .tCL = 22u, .tCWL = 16u, .tBL = 4u,
        .tRAS = 48u, .tRC = 70u, .tRTP = 12u, .tWR = 24u,
        .tCCD_S = 4u, .tCCD_L = 8u, .tRRD_S = 4u, .tRRD_L = 8u,
        .tFAW = 32u, .tWTR_S = 4u, .tWTR_L = 12u, .tRTW = 12u,
        .tREFI = 460u, .tRFC = 112u
    }
};

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t *raw_ctrl = (uint8_t *)glorp_calloc(1, sizeof(DDR4Ctrl) + 32u);
    uintptr_t ctrl_addr = ((uintptr_t)raw_ctrl + 15u) & ~(uintptr_t)15u;
    DDR4Ctrl *ctrl = (DDR4Ctrl *)ctrl_addr;

    uint64_t acc = XXH64(s_ddr4_sentinel_ptr, 16, 0xDD24B42026ULL);
    static const uint32_t trace_lens[4] = { 320u, 256u, 224u, 288u };

    for (uint32_t p = 0; p < 2u; p++) {
        for (uint32_t tk = 0; tk < 4u; tk++) {
            ddr4_init(ctrl, &g_ddr4_profiles[p]);
            uint64_t sig = ddr4_run_trace(ctrl, tk, trace_lens[tk], 0x20261218ULL + p * 101ULL + tk);

            /* Strict cycle-accurate DDR4 invariants */
            if (ctrl->completed_reqs != (uint64_t)trace_lens[tk] || ctrl->q_count != 0u) {
                return 0xDEAD000000000000ULL | ctrl->completed_reqs;
            }
            if (ctrl->row_hits + ctrl->row_misses + ctrl->row_conflicts != ctrl->completed_reqs) {
                return 0xDEAD100000000000ULL | (ctrl->row_hits + ctrl->row_misses + ctrl->row_conflicts);
            }
            if (ctrl->cmd_ref == 0ULL || ctrl->trfc_stalls == 0ULL) {
                return 0xDEAD200000000000ULL | ((uint64_t)p << 8) | tk;
            }
            if (tk == 1u && ctrl->tfaw_stalls == 0ULL) {
                return 0xDEAD300000000000ULL | tk;
            }
            if (tk == 2u && ctrl->row_conflicts == 0ULL) {
                return 0xDEAD400000000000ULL | tk;
            }

            acc = glorp_fnv1a64_u64(acc, sig);
            acc = XXH64(ctrl->banks, sizeof(ctrl->banks), acc);
            acc = glorp_fnv1a64_u64(acc, ctrl->row_hits);
            acc = glorp_fnv1a64_u64(acc, ctrl->row_misses);
            acc = glorp_fnv1a64_u64(acc, ctrl->row_conflicts);
            acc = glorp_fnv1a64_u64(acc, ctrl->tfaw_stalls);
            acc = glorp_fnv1a64_u64(acc, ctrl->trfc_stalls);
            acc = glorp_fnv1a64_u64(acc, ctrl->ccd_l_stalls);
            acc = glorp_fnv1a64_u64(acc, ctrl->wtr_stalls);
            acc = glorp_fnv1a64_u64(acc, ctrl->cmd_act);
            acc = glorp_fnv1a64_u64(acc, ctrl->cmd_pre);
            acc = glorp_fnv1a64_u64(acc, ctrl->cmd_rd);
            acc = glorp_fnv1a64_u64(acc, ctrl->cmd_wr);
            acc = glorp_fnv1a64_u64(acc, ctrl->cmd_ref);
        }
    }

    return acc;
}
