#ifndef GLORP_DDR4_BANK_SIM_H
#define GLORP_DDR4_BANK_SIM_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

#define DDR4_NUM_BG        4u
#define DDR4_BANKS_PER_BG  4u
#define DDR4_TOTAL_BANKS   16u
#define DDR4_QUEUE_CAP     32u

enum DDR4BankState {
    DDR4_IDLE        = 0,
    DDR4_ACTIVATING  = 1,
    DDR4_ACTIVE      = 2,
    DDR4_PRECHARGING = 3,
    DDR4_REFRESHING  = 4
};

enum DDR4CmdKind {
    CMD_NONE = 0,
    CMD_CAS  = 1,
    CMD_ACT  = 2,
    CMD_PRE  = 3
};

typedef struct DDR4Timing {
    uint32_t tRCD;
    uint32_t tRP;
    uint32_t tCL;
    uint32_t tCWL;
    uint32_t tBL;
    uint32_t tRAS;
    uint32_t tRC;
    uint32_t tRTP;
    uint32_t tWR;
    uint32_t tCCD_S;
    uint32_t tCCD_L;
    uint32_t tRRD_S;
    uint32_t tRRD_L;
    uint32_t tFAW;
    uint32_t tWTR_S;
    uint32_t tWTR_L;
    uint32_t tRTW;
    uint32_t tREFI;
    uint32_t tRFC;
} DDR4Timing;

typedef struct DDR4Bank {
    uint8_t  state;
    int32_t  open_row;
    uint64_t state_ready_cycle;
    uint64_t last_act_cycle;
    uint64_t last_rd_cycle;
    uint64_t last_wr_cycle;
    uint64_t last_pre_cycle;
} DDR4Bank;

typedef struct DDR4Req {
    uint32_t req_id;
    uint32_t col;
    uint16_t row;
    uint8_t  bg;
    uint8_t  bank;
    uint8_t  is_write;
    uint8_t  valid;
    uint8_t  classified;
    uint64_t enqueue_cycle;
} DDR4Req;

typedef struct __attribute__((aligned(16))) DDR4Ctrl {
    uint8_t    bank_state_vec[16]; /* 16-byte SIMD mirror of banks[0..15].state */
    DDR4Timing t;
    DDR4Bank   banks[DDR4_TOTAL_BANKS];
    DDR4Req    queue[DDR4_QUEUE_CAP];
    uint32_t   q_count;

    uint64_t   cycle;
    uint64_t   act_window[4];
    uint32_t   act_win_idx;
    uint64_t   last_act_cycle_global;
    uint8_t    last_act_bg;

    uint64_t   last_cas_cycle;
    uint8_t    last_cas_bg;
    uint8_t    last_cas_is_wr;
    uint8_t    has_cas_history;

    uint64_t   next_ref_cycle;
    uint64_t   ref_done_cycle;
    uint8_t    ref_pending;

    /* Architectural & Timing Telemetry */
    uint64_t   cmd_act;
    uint64_t   cmd_pre;
    uint64_t   cmd_rd;
    uint64_t   cmd_wr;
    uint64_t   cmd_ref;
    uint64_t   row_hits;
    uint64_t   row_misses;
    uint64_t   row_conflicts;
    uint64_t   tfaw_stalls;
    uint64_t   trfc_stalls;
    uint64_t   ccd_l_stalls;
    uint64_t   wtr_stalls;
    uint64_t   total_latency;
    uint64_t   completed_reqs;
    uint64_t   cmd_trace_hash;
} DDR4Ctrl;

void ddr4_init(DDR4Ctrl *ctrl, const DDR4Timing *timing);
int  ddr4_enqueue(DDR4Ctrl *ctrl, uint32_t req_id, uint8_t bg, uint8_t bank,
                  uint16_t row, uint32_t col, uint8_t is_write);
void ddr4_tick(DDR4Ctrl *ctrl);
uint64_t ddr4_run_trace(DDR4Ctrl *ctrl, uint32_t trace_kind, uint32_t num_reqs, uint64_t seed);

#endif /* GLORP_DDR4_BANK_SIM_H */
