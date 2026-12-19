#include "warp.h"

/* Count N-way shared SRAM bank conflicts across the 32 banks.
   Same word address in the same bank broadcasts cleanly without conflict. */
static uint64_t count_bank_conflicts(const uint32_t addrs[WARP_LANES], uint32_t active_mask) {
    uint32_t bank_first_addr[32];
    uint8_t  bank_hits[32];
    for (uint32_t b = 0; b < 32; b++) {
        bank_first_addr[b] = 0;
        bank_hits[b] = 0;
    }

    uint64_t max_way = 1;
    for (uint32_t l = 0; l < WARP_LANES; l++) {
        if ((active_mask & (1u << l)) == 0) continue;
        uint32_t a = addrs[l];
        uint32_t bank = a & 31u;
        if (bank_hits[bank] == 0) {
            bank_first_addr[bank] = a;
            bank_hits[bank] = 1;
        } else if (bank_first_addr[bank] != a) {
            bank_hits[bank]++;
            if (bank_hits[bank] > max_way) max_way = bank_hits[bank];
        }
    }
    return (max_way > 1) ? (max_way - 1) : 0;
}

void shared_mem_load(SimtSm *sm, SimtWarp *w, uint8_t rd, uint8_t rs1, int32_t imm) {
    uint32_t addrs[WARP_LANES];
    uint32_t mask = w->active_mask;
    for (uint32_t l = 0; l < WARP_LANES; l++) {
        uint32_t a = (uint32_t)(w->vreg[rs1][l] + imm) & (SHARED_WORDS - 1u);
        addrs[l] = a;
        if (mask & (1u << l)) {
            w->vreg[rd][l] = (int32_t)sm->shared_mem[a];
        }
    }
    sm->shared_loads++;
    sm->bank_conflicts += count_bank_conflicts(addrs, mask);
}

void shared_mem_store(SimtSm *sm, SimtWarp *w, uint8_t rs1, uint8_t rs2, int32_t imm) {
    uint32_t addrs[WARP_LANES];
    uint32_t mask = w->active_mask;
    for (uint32_t l = 0; l < WARP_LANES; l++) {
        uint32_t a = (uint32_t)(w->vreg[rs1][l] + imm) & (SHARED_WORDS - 1u);
        addrs[l] = a;
        if (mask & (1u << l)) {
            sm->shared_mem[a] = (uint32_t)w->vreg[rs2][l];
        }
    }
    sm->shared_stores++;
    sm->bank_conflicts += count_bank_conflicts(addrs, mask);
}

void sm_init(SimtSm *sm, uint32_t *shared_mem, uint32_t *global_mem) {
    memset(sm, 0, sizeof(*sm));
    sm->shared_mem = shared_mem;
    sm->global_mem = global_mem;
}

void sm_launch(SimtSm *sm, const SimtInsn *prog, uint32_t prog_len) {
    sm->prog = prog;
    sm->prog_len = prog_len;

    for (uint32_t wid = 0; wid < NUM_WARPS; wid++) {
        SimtWarp *w = &sm->warps[wid];
        memset(w, 0, sizeof(*w));
        w->warp_id = wid;
        w->active_mask = 0xFFFFFFFFu;
        w->pc = 0;
    }

    /* Round-robin warp scheduler with barrier synchronization */
    uint32_t steps = 0;
    const uint32_t max_steps = 200000u;
    while (steps < max_steps) {
        bool any_alive = false;
        bool all_at_barrier_or_done = true;

        for (uint32_t wid = 0; wid < NUM_WARPS; wid++) {
            SimtWarp *w = &sm->warps[wid];
            if (!w->exited) {
                any_alive = true;
                if (!w->at_barrier) {
                    all_at_barrier_or_done = false;
                    /* Execute a 4-instruction issue quantum per warp */
                    for (uint32_t q = 0; q < 4; q++) {
                        if (w->exited || w->at_barrier || w->pc >= prog_len) {
                            if (w->pc >= prog_len) w->exited = true;
                            break;
                        }
                        warp_exec_insn(sm, w, &prog[w->pc]);
                    }
                }
            }
        }

        if (!any_alive) break;

        if (all_at_barrier_or_done) {
            for (uint32_t wid = 0; wid < NUM_WARPS; wid++) {
                sm->warps[wid].at_barrier = false;
            }
        }
        steps++;
    }
}
