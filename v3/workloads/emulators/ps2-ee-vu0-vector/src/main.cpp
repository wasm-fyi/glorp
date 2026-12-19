#include "vu0.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

void vu0_reset(VU0State *vu) {
    for (int i = 0; i < 32; i++) {
        vu->vf[i] = wasm_f32x4_make(0.0f, 0.0f, 0.0f, 1.0f);
    }
    vu->acc = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < 16; i++) vu->vi[i] = 0;
    vu->q_reg = 1.0f;
    vu->i_reg = 0.0f;
    vu->r_lfsr = 0x13579BDFu;
    vu->mac_flags = 0;
    vu->status_flags = 0;
    vu->clip_flags = 0;
    vu->pc = 0;
    vu->halted = false;
    vu->branch_pending = false;
    vu->branch_target = 0;
    for (size_t i = 0; i < sizeof(vu->vu_mem); i++) vu->vu_mem[i] = 0;
    for (int i = 0; i < 512; i++) {
        vu->upper_prog[i] = 0;
        vu->lower_prog[i] = 0;
        vu->loi_imm[i] = 0.0f;
    }
    vu->cycles = 0;
    vu->upper_ops = 0;
    vu->lower_ops = 0;
    vu->fmac_ops = 0;
    vu->clip_ops = 0;
    vu->branches_taken = 0;
    vu->mem_qwords_rw = 0;
}

static uint64_t vu0_step_tail(VU0State *vu, uint32_t max_cycles) {
    if (vu->halted || vu->cycles >= max_cycles || vu->pc >= 512u) {
        return vu->cycles;
    }

    uint16_t pc_cur = vu->pc;
    uint32_t up = vu->upper_prog[pc_cur];
    uint32_t lo = vu->lower_prog[pc_cur];

    /* Simultaneous VLIW issue snapshot: both Upper & Lower read pre-cycle registers */
    alignas(16) v128_t vf_snap[32];
    for (int i = 0; i < 32; i++) vf_snap[i] = vu->vf[i];
    v128_t acc_snap = vu->acc;
    float q_snap = vu->q_reg;
    float i_snap = vu->i_reg;
    uint16_t vi_snap[16];
    for (int i = 0; i < 16; i++) vi_snap[i] = vu->vi[i];

    uint16_t next_pc = (uint16_t)(pc_cur + 1u);
    if (vu->branch_pending) {
        next_pc = vu->branch_target;
        vu->branch_pending = false;
    }

    vu0_exec_upper(vu, up, vf_snap, acc_snap, q_snap, i_snap);
    vu0_exec_lower(vu, lo, pc_cur, vf_snap, vi_snap);

    vu->pc = next_pc;
    vu->cycles++;

    __attribute__((musttail)) return vu0_step_tail(vu, max_cycles);
}

uint64_t vu0_run(VU0State *vu, uint32_t max_cycles) {
    return vu0_step_tail(vu, max_cycles);
}

static VU0State g_vu0;

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = 0x5053325655303031ULL;

    /* Program 1: 3D MVP transform + OPMULA/OPMSUB + CLIPw.xyz */
    vu0_load_vertex_program(&g_vu0);
    vu0_run(&g_vu0, 50000u);
    if (!g_vu0.halted || g_vu0.clip_ops != 384u || g_vu0.fmac_ops == 0) {
        __builtin_trap();
    }
    h = XXH64(g_vu0.vu_mem + (512u << 4), 512u << 4, h);
    uint64_t stats1[6] = {
        g_vu0.cycles, g_vu0.upper_ops, g_vu0.lower_ops,
        g_vu0.fmac_ops, g_vu0.clip_ops, (uint64_t)g_vu0.vi[5]
    };
    h = XXH64(stats1, sizeof(stats1), h ^ g_vu0.clip_flags);

    /* Program 2: Particle simulation with BAL/JR, LOI, MR32, MAX/MINI */
    vu0_load_particle_program(&g_vu0);
    vu0_run(&g_vu0, 50000u);
    if (!g_vu0.halted || g_vu0.branches_taken == 0 || g_vu0.mem_qwords_rw == 0) {
        __builtin_trap();
    }
    h = XXH64(g_vu0.vu_mem, 64u << 4, h);
    uint64_t stats2[6] = {
        g_vu0.cycles, g_vu0.upper_ops, g_vu0.lower_ops,
        g_vu0.fmac_ops, g_vu0.branches_taken, g_vu0.mem_qwords_rw
    };
    h = XXH64(stats2, sizeof(stats2), h ^ g_vu0.mac_flags);

    return h;
}
