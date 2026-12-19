#include "hbm2.hpp"

namespace hbm2 {

void init_controller(Controller &mc) {
    memset(&mc, 0, sizeof(mc));
    for (uint32_t c = 0; c < NUM_CHANNELS; c++) {
        mc.ch[c].next_refresh_due = T_REFI + c * 97u;
        mc.ch[c].last_bank_group = 0xFFu;
    }
}

bool enqueue_req(PseudoChannel &pc, const MemReq &req) {
    QueueSlot *q = req.is_write ? pc.wr_q : pc.rd_q;
    uint32_t &cnt = req.is_write ? pc.wr_count : pc.rd_count;
    if (cnt >= QUEUE_CAP) return false;
    for (uint32_t i = 0; i < QUEUE_CAP; i++) {
        if (!q[i].occupied) {
            q[i].req = req;
            q[i].occupied = true;
            cnt++;
            return true;
        }
    }
    return false;
}

// Relaxed-SIMD parallel bank-hit vector check across all 16 banks of a pseudo-channel.
// Returns a 16-bit mask where bit b = 1 iff bank b is open and holds `target_row`.
static inline uint32_t probe_open_banks_simd(Controller &mc, const PseudoChannel &pc, uint16_t target_row) {
    v128_t row_lo = wasm_i16x8_splat((int16_t)target_row);
    v128_t b0_rows = wasm_v128_load(&pc.bank_open_row[0]);
    v128_t b1_rows = wasm_v128_load(&pc.bank_open_row[8]);

    v128_t open_vec = wasm_v128_load(pc.bank_row_open);
    v128_t open_nz  = wasm_i8x16_gt(open_vec, wasm_i8x16_splat(0));

    v128_t eq0 = wasm_i16x8_eq(b0_rows, row_lo);
    v128_t eq1 = wasm_i16x8_eq(b1_rows, row_lo);
    v128_t hit_bytes = wasm_i8x16_narrow_i16x8(eq0, eq1);

    // Wasm 3.0 relaxed_laneselect with canonical all-0/all-(-1) mask
    v128_t valid_hits = wasm_i8x16_relaxed_laneselect(hit_bytes, wasm_i8x16_splat(0), open_nz);
    mc.relaxed_simd_probes++;
    return (uint32_t)wasm_i8x16_bitmask(valid_hits);
}

static inline bool faw_allows_act(const PseudoChannel &pc, uint32_t cycle) {
    return cycle >= pc.last_act_cycles[pc.act_ring_idx] + T_FAW;
}

static inline void record_act(PseudoChannel &pc, uint32_t cycle) {
    pc.last_act_cycles[pc.act_ring_idx] = cycle;
    pc.act_ring_idx = (pc.act_ring_idx + 1u) & 3u;
}

// Select best request index from queue using FR-FCFS:
// 1. Ready Row-Hit (oldest arrival_cycle)
// 2. Ready Row-Miss / Empty bank (oldest arrival_cycle)
// 3. Ready Row-Conflict needing Precharge (oldest arrival_cycle)
static int32_t pick_frfcfs(Controller &mc, PseudoChannel &pc, QueueSlot *q, bool is_write, uint32_t cycle) {
    int32_t best_hit = -1;
    uint32_t best_hit_arr = 0xFFFFFFFFu;
    int32_t best_miss = -1;
    uint32_t best_miss_arr = 0xFFFFFFFFu;
    int32_t best_conf = -1;
    uint32_t best_conf_arr = 0xFFFFFFFFu;

    uint32_t turn_ready = is_write ? pc.rd_to_wr_ready : pc.wr_to_rd_ready;
    if (cycle < turn_ready) return -1;

    for (uint32_t i = 0; i < QUEUE_CAP; i++) {
        if (!q[i].occupied) continue;
        const MemReq &r = q[i].req;
        const BankState &b = pc.banks[r.bank];
        uint32_t bg = r.bank >> 2;
        uint32_t ccd_ready = (bg == pc.last_bank_group) ? pc.next_ccd_l : pc.next_ccd_s;

        // Probe bank row hit status via relaxed SIMD
        uint32_t hit_mask = probe_open_banks_simd(mc, pc, r.row);
        bool is_hit = ((hit_mask >> r.bank) & 1u) != 0;

        if (is_hit) {
            uint32_t cas_ready = is_write ? b.wr_ready : b.rd_ready;
            if (cycle >= cas_ready && cycle >= ccd_ready) {
                if (r.arrival_cycle < best_hit_arr) {
                    best_hit_arr = r.arrival_cycle;
                    best_hit = (int32_t)i;
                }
            }
        } else if (!b.row_open) {
            if (cycle >= b.act_ready && faw_allows_act(pc, cycle)) {
                if (r.arrival_cycle < best_miss_arr) {
                    best_miss_arr = r.arrival_cycle;
                    best_miss = (int32_t)i;
                }
            }
        } else {
            if (cycle >= b.pre_ready && cycle >= b.ras_ready) {
                if (r.arrival_cycle < best_conf_arr) {
                    best_conf_arr = r.arrival_cycle;
                    best_conf = (int32_t)i;
                }
            }
        }
    }

    if (best_hit >= 0) return best_hit;
    if (best_miss >= 0) return best_miss;
    return best_conf;
}

static void execute_slot(PseudoChannel &pc, QueueSlot *q, int32_t idx, bool is_write, uint32_t cycle) {
    MemReq r = q[idx].req;
    BankState &b = pc.banks[r.bank];
    uint32_t bg = r.bank >> 2;

    if (b.row_open && b.open_row == r.row) {
        // Issue CAS RD/WR directly
        pc.row_hits++;
        if (is_write) {
            pc.writes_served++;
            pc.wr_to_rd_ready = cycle + T_CWL + ((bg == pc.last_bank_group) ? T_WTR_L : T_WTR_S);
        } else {
            pc.reads_served++;
            pc.rd_to_wr_ready = cycle + T_CAS + T_RTW;
        }
        pc.next_ccd_s = cycle + T_CCD_S;
        pc.next_ccd_l = cycle + T_CCD_L;
        pc.last_bank_group = bg;
        b.pre_ready = cycle + (is_write ? (T_CWL + 8u) : 4u);
        pc.total_latency += (cycle - r.arrival_cycle) + (is_write ? T_CWL : T_CAS);

        q[idx].occupied = false;
        if (is_write) pc.wr_count--; else pc.rd_count--;
    } else if (!b.row_open) {
        // Issue ACTIVATE
        pc.row_misses++;
        b.row_open = true;
        b.open_row = r.row;
        pc.bank_row_open[r.bank] = 1;
        pc.bank_open_row[r.bank] = r.row;
        b.rd_ready = cycle + T_RCD;
        b.wr_ready = cycle + T_RCD;
        b.ras_ready = cycle + T_RAS;
        record_act(pc, cycle);
        // Update RRD across banks in same/different bank groups
        for (uint32_t ob = 0; ob < NUM_BANKS; ob++) {
            if (ob == r.bank) continue;
            uint32_t rrd = ((ob >> 2) == bg) ? T_RRD_L : T_RRD_S;
            if (pc.banks[ob].act_ready < cycle + rrd) {
                pc.banks[ob].act_ready = cycle + rrd;
            }
        }
    } else {
        // Issue PRECHARGE due to row conflict
        pc.row_conflicts++;
        b.row_open = false;
        pc.bank_row_open[r.bank] = 0;
        b.act_ready = cycle + T_RP;
    }
    pc.last_cmd_cycle = cycle;
}

// Tail-call FSM stepping all 8 pseudo-channels
static void step_fsm(Controller &mc, uint32_t ch_idx, ArbOp op) {
    mc.tail_dispatches++;
    if (op == ArbOp::Done || ch_idx >= NUM_CHANNELS) return;

    PseudoChannel &pc = mc.ch[ch_idx];
    uint32_t cycle = mc.cycle;

    switch (op) {
    case ArbOp::StepChannel: {
        if (cycle < pc.refresh_done_cycle) {
            [[clang::musttail]] return step_fsm(mc, ch_idx + 1u, (ch_idx + 1u < NUM_CHANNELS) ? ArbOp::StepChannel : ArbOp::Done);
        }
        if (cycle >= pc.next_refresh_due && pc.rd_count + pc.wr_count < 96u) {
            [[clang::musttail]] return step_fsm(mc, ch_idx, ArbOp::IssueRefresh);
        }
        // Watermark hysteresis for R/W bus turnaround
        if (!pc.drain_writes) {
            if (pc.wr_count >= 48u || (pc.rd_count == 0 && pc.wr_count > 0)) {
                pc.drain_writes = true;
                pc.turnarounds++;
            }
        } else {
            if (pc.wr_count <= 16u && pc.rd_count > 0) {
                pc.drain_writes = false;
                pc.turnarounds++;
            } else if (pc.wr_count == 0 && pc.rd_count > 0) {
                pc.drain_writes = false;
                pc.turnarounds++;
            }
        }
        ArbOp next_op = pc.drain_writes ? ArbOp::DrainWriteQueue : ArbOp::DrainReadQueue;
        [[clang::musttail]] return step_fsm(mc, ch_idx, next_op);
    }

    case ArbOp::IssueRefresh: {
        for (uint32_t b = 0; b < NUM_BANKS; b++) {
            pc.banks[b].row_open = false;
            pc.bank_row_open[b] = 0;
            pc.banks[b].act_ready = cycle + T_RFC;
        }
        pc.refresh_done_cycle = cycle + T_RFC;
        pc.next_refresh_due = cycle + T_REFI;
        pc.refreshes++;
        [[clang::musttail]] return step_fsm(mc, ch_idx + 1u, (ch_idx + 1u < NUM_CHANNELS) ? ArbOp::StepChannel : ArbOp::Done);
    }

    case ArbOp::DrainWriteQueue: {
        int32_t idx = pick_frfcfs(mc, pc, pc.wr_q, true, cycle);
        if (idx >= 0) execute_slot(pc, pc.wr_q, idx, true, cycle);
        [[clang::musttail]] return step_fsm(mc, ch_idx + 1u, (ch_idx + 1u < NUM_CHANNELS) ? ArbOp::StepChannel : ArbOp::Done);
    }

    case ArbOp::DrainReadQueue: {
        int32_t idx = pick_frfcfs(mc, pc, pc.rd_q, false, cycle);
        if (idx >= 0) execute_slot(pc, pc.rd_q, idx, false, cycle);
        [[clang::musttail]] return step_fsm(mc, ch_idx + 1u, (ch_idx + 1u < NUM_CHANNELS) ? ArbOp::StepChannel : ArbOp::Done);
    }

    case ArbOp::Done:
        return;
    }
}

void run_simulation(Controller &mc, const MemReq *trace, uint32_t count) {
    uint32_t issued = 0;
    const uint32_t max_cycles = 40000u;

    while (mc.cycle < max_cycles) {
        // Inject up to 4 trace requests per cycle (spread across 8 HBM2 channels)
        for (uint32_t k = 0; k < 4u && issued < count; k++) {
            MemReq r = trace[issued];
            if (r.arrival_cycle > mc.cycle) break;
            PseudoChannel &pc = mc.ch[r.channel];
            r.arrival_cycle = mc.cycle;
            if (!enqueue_req(pc, r)) break;
            issued++;
        }

        step_fsm(mc, 0, ArbOp::StepChannel);
        mc.cycle++;

        if (issued >= count) {
            bool all_empty = true;
            for (uint32_t c = 0; c < NUM_CHANNELS; c++) {
                if (mc.ch[c].rd_count > 0 || mc.ch[c].wr_count > 0) {
                    all_empty = false;
                    break;
                }
            }
            if (all_empty) break;
        }
    }
}

} // namespace hbm2
