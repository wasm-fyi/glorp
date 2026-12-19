#include "ddr4.h"
#include "glorp_shim.h"

void ddr4_init(DDR4Ctrl *ctrl, const DDR4Timing *timing) {
    ctrl->t = *timing;
    for (uint32_t i = 0; i < DDR4_TOTAL_BANKS; i++) {
        ctrl->banks[i].state = DDR4_IDLE;
        ctrl->banks[i].open_row = -1;
        ctrl->banks[i].state_ready_cycle = 0ULL;
        ctrl->banks[i].last_act_cycle = 0ULL;
        ctrl->banks[i].last_rd_cycle = 0ULL;
        ctrl->banks[i].last_wr_cycle = 0ULL;
        ctrl->banks[i].last_pre_cycle = 0ULL;
        ctrl->bank_state_vec[i] = DDR4_IDLE;
    }
    for (uint32_t i = 0; i < DDR4_QUEUE_CAP; i++) {
        ctrl->queue[i].valid = 0u;
    }
    ctrl->q_count = 0u;

    ctrl->cycle = 128ULL;
    for (uint32_t i = 0; i < 4u; i++) ctrl->act_window[i] = 0ULL;
    ctrl->act_win_idx = 0u;
    ctrl->last_act_cycle_global = 0ULL;
    ctrl->last_act_bg = 0u;

    ctrl->last_cas_cycle = 0ULL;
    ctrl->last_cas_bg = 0u;
    ctrl->last_cas_is_wr = 0u;
    ctrl->has_cas_history = 0u;

    ctrl->next_ref_cycle = ctrl->cycle + timing->tREFI;
    ctrl->ref_done_cycle = 0ULL;
    ctrl->ref_pending = 0u;

    ctrl->cmd_act = 0ULL;
    ctrl->cmd_pre = 0ULL;
    ctrl->cmd_rd = 0ULL;
    ctrl->cmd_wr = 0ULL;
    ctrl->cmd_ref = 0ULL;
    ctrl->row_hits = 0ULL;
    ctrl->row_misses = 0ULL;
    ctrl->row_conflicts = 0ULL;
    ctrl->tfaw_stalls = 0ULL;
    ctrl->trfc_stalls = 0ULL;
    ctrl->ccd_l_stalls = 0ULL;
    ctrl->wtr_stalls = 0ULL;
    ctrl->total_latency = 0ULL;
    ctrl->completed_reqs = 0ULL;
    ctrl->cmd_trace_hash = glorp_fnv1a64_init();
}

int ddr4_enqueue(DDR4Ctrl *ctrl, uint32_t req_id, uint8_t bg, uint8_t bank,
                 uint16_t row, uint32_t col, uint8_t is_write) {
    for (uint32_t i = 0; i < DDR4_QUEUE_CAP; i++) {
        if (!ctrl->queue[i].valid) {
            ctrl->queue[i].req_id = req_id;
            ctrl->queue[i].bg = bg & 3u;
            ctrl->queue[i].bank = bank & 3u;
            ctrl->queue[i].row = row;
            ctrl->queue[i].col = col;
            ctrl->queue[i].is_write = is_write ? 1u : 0u;
            ctrl->queue[i].valid = 1u;
            ctrl->queue[i].classified = 0u;
            ctrl->queue[i].enqueue_cycle = ctrl->cycle;
            ctrl->q_count++;
            return 1;
        }
    }
    return 0;
}

static int bank_can_precharge(const DDR4Ctrl *ctrl, const DDR4Bank *b) {
    uint64_t cyc = ctrl->cycle;
    if (b->state != DDR4_ACTIVE) return 0;
    if (cyc < b->state_ready_cycle) return 0; /* tRCD */
    if (cyc < b->last_act_cycle + ctrl->t.tRAS) return 0;
    if (b->last_rd_cycle > 0ULL && cyc < b->last_rd_cycle + ctrl->t.tRTP) return 0;
    if (b->last_wr_cycle > 0ULL &&
        cyc < b->last_wr_cycle + ctrl->t.tCWL + ctrl->t.tBL + ctrl->t.tWR) return 0;
    return 1;
}

static int bank_has_ready_row_hit(const DDR4Ctrl *ctrl, uint8_t bg, uint8_t bank, int32_t open_row) {
    for (uint32_t i = 0; i < DDR4_QUEUE_CAP; i++) {
        const DDR4Req *q = &ctrl->queue[i];
        if (q->valid && q->bg == bg && q->bank == bank && (int32_t)q->row == open_row) {
            return 1;
        }
    }
    return 0;
}

/* Relaxed-SIMD bank-group FSM readiness summary across all 16 banks */
static uint32_t simd_bank_urgency_sum(const DDR4Ctrl *ctrl) {
    /* Weight LUT for states: 0=IDLE(1), 1=ACT(4), 2=ACTIVE(8), 3=PRE(3), 4=REF(15) */
    static const uint8_t state_lut[16] = {1, 4, 8, 3, 15, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
    v128_t lut = wasm_v128_load(state_lut);
    v128_t st = wasm_v128_load(ctrl->bank_state_vec);
    v128_t in_rng = wasm_u8x16_lt(st, wasm_u8x16_splat(16));
    v128_t safe_st = wasm_v128_and(st, wasm_i8x16_splat(0x0F));
    v128_t weights = wasm_i8x16_relaxed_swizzle(lut, safe_st);
    weights = wasm_i8x16_relaxed_laneselect(weights, wasm_i8x16_splat(0), in_rng);

    v128_t ones = wasm_i8x16_splat(1);
    v128_t sums = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(weights, ones, wasm_i32x4_splat(0));
    return (uint32_t)wasm_i32x4_extract_lane(sums, 0) +
           (uint32_t)wasm_i32x4_extract_lane(sums, 1) +
           (uint32_t)wasm_i32x4_extract_lane(sums, 2) +
           (uint32_t)wasm_i32x4_extract_lane(sums, 3);
}

void ddr4_tick(DDR4Ctrl *ctrl) {
    uint64_t cyc = ctrl->cycle;

    /* 1. Advance bank FSM state transitions */
    for (uint32_t i = 0; i < DDR4_TOTAL_BANKS; i++) {
        DDR4Bank *b = &ctrl->banks[i];
        if (b->state == DDR4_ACTIVATING && cyc >= b->state_ready_cycle) {
            b->state = DDR4_ACTIVE;
        } else if ((b->state == DDR4_PRECHARGING || b->state == DDR4_REFRESHING) &&
                   cyc >= b->state_ready_cycle) {
            b->state = DDR4_IDLE;
            b->open_row = -1;
        }
        ctrl->bank_state_vec[i] = b->state;
    }

    uint32_t bank_urgency = simd_bank_urgency_sum(ctrl);

    /* 2. Check periodic tREFI refresh trigger */
    if (cyc >= ctrl->next_ref_cycle && !ctrl->ref_pending) {
        ctrl->ref_pending = 1u;
    }

    /* 3. Handle ongoing tRFC refresh stall */
    if (cyc < ctrl->ref_done_cycle) {
        ctrl->trfc_stalls++;
        ctrl->cycle++;
        return;
    }

    /* 4. Drain open banks & execute all-bank REF when refresh is pending */
    if (ctrl->ref_pending) {
        ctrl->trfc_stalls++;
        int all_idle = 1;
        for (uint32_t i = 0; i < DDR4_TOTAL_BANKS; i++) {
            DDR4Bank *b = &ctrl->banks[i];
            if (b->state != DDR4_IDLE) {
                all_idle = 0;
                if (bank_can_precharge(ctrl, b)) {
                    b->state = DDR4_PRECHARGING;
                    b->state_ready_cycle = cyc + ctrl->t.tRP;
                    b->last_pre_cycle = cyc;
                    ctrl->bank_state_vec[i] = b->state;
                    ctrl->cmd_pre++;
                    ctrl->cmd_trace_hash = glorp_fnv1a64_u64(ctrl->cmd_trace_hash, (cyc << 8) | 0x30u | i);
                    ctrl->cycle++;
                    return;
                }
            }
        }
        if (all_idle) {
            for (uint32_t i = 0; i < DDR4_TOTAL_BANKS; i++) {
                ctrl->banks[i].state = DDR4_REFRESHING;
                ctrl->banks[i].state_ready_cycle = cyc + ctrl->t.tRFC;
                ctrl->bank_state_vec[i] = DDR4_REFRESHING;
            }
            ctrl->cmd_ref++;
            ctrl->ref_pending = 0u;
            ctrl->ref_done_cycle = cyc + ctrl->t.tRFC;
            ctrl->next_ref_cycle = cyc + ctrl->t.tREFI;
            ctrl->cmd_trace_hash = glorp_fnv1a64_u64(ctrl->cmd_trace_hash, (cyc << 8) | 0xFFu);
        }
        ctrl->cycle++;
        return;
    }

    /* 5. FR-FCFS Command Queue Evaluation using Relaxed-SIMD Priority Scoring */
    int32_t  best_idx = -1;
    uint8_t  best_cmd = CMD_NONE;
    int32_t  best_score = -1;

    /* Evaluate queue in 4-entry batches */
    for (uint32_t base = 0; base < DDR4_QUEUE_CAP; base += 4u) {
        int8_t  feat[16];
        int8_t  wght[16];
        float   f_base[4];
        float   f_age[4];
        uint8_t cand_cmd[4];

        for (uint32_t k = 0; k < 4u; k++) {
            uint32_t idx = base + k;
            const DDR4Req *q = &ctrl->queue[idx];
            cand_cmd[k] = CMD_NONE;
            feat[k * 4u + 0u] = 0;
            feat[k * 4u + 1u] = 0;
            feat[k * 4u + 2u] = 0;
            feat[k * 4u + 3u] = 0;
            wght[k * 4u + 0u] = 64; /* CAS ready weight (7-bit [0..127]) */
            wght[k * 4u + 1u] = 28; /* ACT ready weight */
            wght[k * 4u + 2u] = 14; /* PRE ready weight */
            wght[k * 4u + 3u] = 1;  /* Age tie-break weight */
            f_base[k] = 0.0f;
            f_age[k]  = 0.0f;

            if (!q->valid) continue;

            uint32_t bidx = (uint32_t)q->bg * 4u + (uint32_t)q->bank;
            const DDR4Bank *b = &ctrl->banks[bidx];

            if (b->state == DDR4_ACTIVE && b->open_row == (int32_t)q->row) {
                if (cyc >= b->state_ready_cycle) {
                    int cas_ok = 1;
                    if (ctrl->has_cas_history) {
                        uint32_t ccd = (ctrl->last_cas_bg == q->bg) ? ctrl->t.tCCD_L : ctrl->t.tCCD_S;
                        if (cyc < ctrl->last_cas_cycle + ccd) {
                            cas_ok = 0;
                            if (ctrl->last_cas_bg == q->bg && cyc >= ctrl->last_cas_cycle + ctrl->t.tCCD_S) {
                                ctrl->ccd_l_stalls++;
                            }
                        }
                        if (cas_ok && ctrl->last_cas_is_wr && !q->is_write) {
                            uint32_t wtr = (ctrl->last_cas_bg == q->bg) ? ctrl->t.tWTR_L : ctrl->t.tWTR_S;
                            uint64_t wr_end = ctrl->last_cas_cycle + ctrl->t.tCWL + ctrl->t.tBL;
                            if (cyc < wr_end + wtr) {
                                cas_ok = 0;
                                ctrl->wtr_stalls++;
                            }
                        }
                        if (cas_ok && !ctrl->last_cas_is_wr && q->is_write) {
                            if (cyc < ctrl->last_cas_cycle + ctrl->t.tRTW) {
                                cas_ok = 0;
                            }
                        }
                    }
                    if (cas_ok) {
                        cand_cmd[k] = CMD_CAS;
                        feat[k * 4u + 0u] = 16;
                    }
                }
            } else if (b->state == DDR4_IDLE) {
                if (cyc >= b->state_ready_cycle && cyc >= b->last_act_cycle + ctrl->t.tRC) {
                    uint32_t rrd = (ctrl->cmd_act > 0ULL && ctrl->last_act_bg == q->bg) ? ctrl->t.tRRD_L : ctrl->t.tRRD_S;
                    int act_ok = (ctrl->cmd_act == 0ULL || cyc >= ctrl->last_act_cycle_global + rrd);
                    if (act_ok && ctrl->cmd_act >= 4ULL) {
                        if (cyc < ctrl->act_window[ctrl->act_win_idx] + ctrl->t.tFAW) {
                            act_ok = 0;
                            ctrl->tfaw_stalls++;
                        }
                    }
                    if (act_ok) {
                        cand_cmd[k] = CMD_ACT;
                        feat[k * 4u + 1u] = 8;
                    }
                }
            } else if (b->state == DDR4_ACTIVE && b->open_row != (int32_t)q->row) {
                if (!bank_has_ready_row_hit(ctrl, q->bg, q->bank, b->open_row) &&
                    bank_can_precharge(ctrl, b)) {
                    cand_cmd[k] = CMD_PRE;
                    feat[k * 4u + 2u] = 4;
                }
            }

            if (cand_cmd[k] != CMD_NONE) {
                uint64_t age = cyc - q->enqueue_cycle;
                uint32_t capped_age = (age > 120ULL) ? 120u : (uint32_t)age;
                feat[k * 4u + 3u] = (int8_t)(capped_age >> 2);
                f_base[k] = (float)(32u - idx); /* FCFS deterministic tie-breaker */
                f_age[k]  = (float)(capped_age + (bank_urgency & 3u));
            }
        }

        v128_t v_feat = wasm_v128_load(feat);
        v128_t v_wght = wasm_v128_load(wght);
        v128_t v_dot  = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(v_feat, v_wght, wasm_i32x4_splat(0));

        /* Combine integer dot priority with exact integer-float FCFS tie-breaker via relaxed FMA */
        v128_t vf_dot  = wasm_f32x4_convert_i32x4(v_dot);
        v128_t vf_base = wasm_v128_load(f_base);
        v128_t vf_age  = wasm_v128_load(f_age);
        v128_t vf_tot  = wasm_f32x4_relaxed_madd(vf_dot, wasm_f32x4_splat(64.0f), vf_base);
        vf_tot = wasm_f32x4_relaxed_madd(vf_age, wasm_f32x4_splat(1.0f), vf_tot);
        v128_t v_tot   = wasm_i32x4_relaxed_trunc_f32x4(vf_tot);

        /* Zero out invalid entries using relaxed_laneselect */
        v128_t v_valid = wasm_i32x4_make(
            cand_cmd[0] ? -1 : 0, cand_cmd[1] ? -1 : 0,
            cand_cmd[2] ? -1 : 0, cand_cmd[3] ? -1 : 0);
        v_tot = wasm_i32x4_relaxed_laneselect(v_tot, wasm_i32x4_splat(-1), v_valid);

        int32_t scores[4];
        wasm_v128_store(scores, v_tot);
        for (uint32_t k = 0; k < 4u; k++) {
            if (cand_cmd[k] != CMD_NONE && scores[k] > best_score) {
                best_score = scores[k];
                best_idx = (int32_t)(base + k);
                best_cmd = cand_cmd[k];
            }
        }
    }

    /* 6. Issue the selected DDR4 command */
    if (best_idx >= 0) {
        DDR4Req *req = &ctrl->queue[best_idx];
        uint32_t bidx = (uint32_t)req->bg * 4u + (uint32_t)req->bank;
        DDR4Bank *b = &ctrl->banks[bidx];

        if (best_cmd == CMD_CAS) {
            if (!req->classified) {
                ctrl->row_hits++;
                req->classified = 1u;
            }
            if (req->is_write) {
                b->last_wr_cycle = cyc;
                ctrl->cmd_wr++;
            } else {
                b->last_rd_cycle = cyc;
                ctrl->cmd_rd++;
            }
            ctrl->last_cas_cycle = cyc;
            ctrl->last_cas_bg = req->bg;
            ctrl->last_cas_is_wr = req->is_write;
            ctrl->has_cas_history = 1u;

            uint64_t finish_cyc = cyc + (req->is_write ? (ctrl->t.tCWL + ctrl->t.tBL)
                                                       : (ctrl->t.tCL + ctrl->t.tBL));
            ctrl->total_latency += (finish_cyc - req->enqueue_cycle);
            ctrl->completed_reqs++;
            ctrl->cmd_trace_hash = glorp_fnv1a64_u64(
                ctrl->cmd_trace_hash,
                (cyc << 16) | ((uint64_t)req->is_write << 12) | ((uint64_t)bidx << 8) | (req->col & 0xFFu));

            req->valid = 0u;
            ctrl->q_count--;
        } else if (best_cmd == CMD_ACT) {
            if (!req->classified) {
                ctrl->row_misses++;
                req->classified = 1u;
            }
            b->state = DDR4_ACTIVATING;
            b->open_row = (int32_t)req->row;
            b->state_ready_cycle = cyc + ctrl->t.tRCD;
            b->last_act_cycle = cyc;
            ctrl->bank_state_vec[bidx] = b->state;

            ctrl->act_window[ctrl->act_win_idx] = cyc;
            ctrl->act_win_idx = (ctrl->act_win_idx + 1u) & 3u;
            ctrl->last_act_cycle_global = cyc;
            ctrl->last_act_bg = req->bg;
            ctrl->cmd_act++;
            ctrl->cmd_trace_hash = glorp_fnv1a64_u64(
                ctrl->cmd_trace_hash,
                (cyc << 16) | (0x1000u) | ((uint64_t)bidx << 8) | (req->row & 0xFFu));
        } else if (best_cmd == CMD_PRE) {
            if (!req->classified) {
                ctrl->row_conflicts++;
                req->classified = 1u;
            }
            b->state = DDR4_PRECHARGING;
            b->state_ready_cycle = cyc + ctrl->t.tRP;
            b->last_pre_cycle = cyc;
            ctrl->bank_state_vec[bidx] = b->state;
            ctrl->cmd_pre++;
            ctrl->cmd_trace_hash = glorp_fnv1a64_u64(
                ctrl->cmd_trace_hash,
                (cyc << 16) | (0x2000u) | ((uint64_t)bidx << 8));
        }
    }

    ctrl->cycle++;
}
