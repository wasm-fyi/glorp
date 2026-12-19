#include "warp.h"

static inline int32_t popcount32(uint32_t x) {
    return __builtin_popcount(x);
}

/* Convert a 32-bit lane mask into 4x4-byte canonical all-0 / all-(-1) v128 masks
   for chunk c in 0..7 (lanes 4*c .. 4*c+3). */
static inline v128_t mask_to_v128(uint32_t mask, uint32_t chunk) {
    uint32_t bits = (mask >> (chunk * 4u)) & 0xFu;
    int32_t m0 = (bits & 1u) ? -1 : 0;
    int32_t m1 = (bits & 2u) ? -1 : 0;
    int32_t m2 = (bits & 4u) ? -1 : 0;
    int32_t m3 = (bits & 8u) ? -1 : 0;
    return wasm_i32x4_make(m0, m1, m2, m3);
}

static inline void write_masked_reg(int32_t *dst, const int32_t *val, uint32_t active_mask) {
    for (uint32_t c = 0; c < 8; c++) {
        v128_t m = mask_to_v128(active_mask, c);
        v128_t oldv = wasm_v128_load(&dst[c * 4]);
        v128_t newv = wasm_v128_load(&val[c * 4]);
        v128_t res = wasm_i32x4_relaxed_laneselect(newv, oldv, m);
        wasm_v128_store(&dst[c * 4], res);
    }
}

void warp_exec_insn(SimtSm *sm, SimtWarp *w, const SimtInsn *ins) {
    uint32_t mask = w->active_mask;
    if (mask == 0 && ins->op != OP_SYNC) {
        w->pc++;
        return;
    }

    sm->insn_issued++;
    sm->active_thread_ops += (uint64_t)popcount32(mask);

    __attribute__((aligned(16))) int32_t tmp[WARP_LANES];

    switch (ins->op) {
    case OP_NOP:
        w->pc++;
        break;

    case OP_MOVI: {
        v128_t v = wasm_i32x4_splat(ins->imm);
        for (uint32_t c = 0; c < 8; c++) wasm_v128_store(&tmp[c * 4], v);
        write_masked_reg(w->vreg[ins->rd], tmp, mask);
        sm->relaxed_simd_ops += 8;
        w->pc++;
        break;
    }

    case OP_TID: {
        int32_t base = (int32_t)(w->warp_id * WARP_LANES);
        for (uint32_t l = 0; l < WARP_LANES; l++) tmp[l] = base + (int32_t)l;
        write_masked_reg(w->vreg[ins->rd], tmp, mask);
        w->pc++;
        break;
    }

    case OP_LANEID: {
        for (uint32_t l = 0; l < WARP_LANES; l++) tmp[l] = (int32_t)l;
        write_masked_reg(w->vreg[ins->rd], tmp, mask);
        w->pc++;
        break;
    }

    case OP_IADD: {
        for (uint32_t c = 0; c < 8; c++) {
            v128_t a = wasm_v128_load(&w->vreg[ins->rs1][c * 4]);
            v128_t b = wasm_v128_load(&w->vreg[ins->rs2][c * 4]);
            v128_t sum = wasm_i32x4_add(a, b);
            v128_t m = mask_to_v128(mask, c);
            v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
            wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(sum, oldv, m));
        }
        sm->relaxed_simd_ops += 8;
        w->pc++;
        break;
    }

    case OP_IADDI: {
        v128_t immv = wasm_i32x4_splat(ins->imm);
        for (uint32_t c = 0; c < 8; c++) {
            v128_t a = wasm_v128_load(&w->vreg[ins->rs1][c * 4]);
            v128_t sum = wasm_i32x4_add(a, immv);
            v128_t m = mask_to_v128(mask, c);
            v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
            wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(sum, oldv, m));
        }
        sm->relaxed_simd_ops += 8;
        w->pc++;
        break;
    }

    case OP_ISUB: {
        for (uint32_t c = 0; c < 8; c++) {
            v128_t a = wasm_v128_load(&w->vreg[ins->rs1][c * 4]);
            v128_t b = wasm_v128_load(&w->vreg[ins->rs2][c * 4]);
            v128_t diff = wasm_i32x4_sub(a, b);
            v128_t m = mask_to_v128(mask, c);
            v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
            wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(diff, oldv, m));
        }
        sm->relaxed_simd_ops += 8;
        w->pc++;
        break;
    }

    case OP_IMAD: {
        for (uint32_t c = 0; c < 8; c++) {
            v128_t a = wasm_v128_load(&w->vreg[ins->rs1][c * 4]);
            v128_t b = wasm_v128_load(&w->vreg[ins->rs2][c * 4]);
            v128_t d = wasm_v128_load(&w->vreg[ins->rs3][c * 4]);
            v128_t res = wasm_i32x4_add(wasm_i32x4_mul(a, b), d);
            v128_t m = mask_to_v128(mask, c);
            v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
            wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(res, oldv, m));
        }
        sm->relaxed_simd_ops += 8;
        w->pc++;
        break;
    }

    case OP_ISHL:
        for (uint32_t l = 0; l < WARP_LANES; l++) {
            if (mask & (1u << l)) {
                uint32_t sh = (uint32_t)w->vreg[ins->rs2][l] & 31u;
                w->vreg[ins->rd][l] = (int32_t)(((uint32_t)w->vreg[ins->rs1][l]) << sh);
            }
        }
        w->pc++;
        break;

    case OP_ISHR:
        for (uint32_t l = 0; l < WARP_LANES; l++) {
            if (mask & (1u << l)) {
                uint32_t sh = (uint32_t)w->vreg[ins->rs2][l] & 31u;
                w->vreg[ins->rd][l] = (int32_t)(((uint32_t)w->vreg[ins->rs1][l]) >> sh);
            }
        }
        w->pc++;
        break;

    case OP_IAND:
        for (uint32_t c = 0; c < 8; c++) {
            v128_t a = wasm_v128_load(&w->vreg[ins->rs1][c * 4]);
            v128_t b = wasm_v128_load(&w->vreg[ins->rs2][c * 4]);
            v128_t res = wasm_v128_and(a, b);
            v128_t m = mask_to_v128(mask, c);
            v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
            wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(res, oldv, m));
        }
        sm->relaxed_simd_ops += 8;
        w->pc++;
        break;

    case OP_IXOR:
        for (uint32_t c = 0; c < 8; c++) {
            v128_t a = wasm_v128_load(&w->vreg[ins->rs1][c * 4]);
            v128_t b = wasm_v128_load(&w->vreg[ins->rs2][c * 4]);
            v128_t res = wasm_v128_xor(a, b);
            v128_t m = mask_to_v128(mask, c);
            v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
            wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(res, oldv, m));
        }
        sm->relaxed_simd_ops += 8;
        w->pc++;
        break;

    case OP_ISETP_LT: {
        uint32_t p = w->pred[ins->rd];
        for (uint32_t l = 0; l < WARP_LANES; l++) {
            if (mask & (1u << l)) {
                if (w->vreg[ins->rs1][l] < w->vreg[ins->rs2][l]) p |= (1u << l);
                else p &= ~(1u << l);
            }
        }
        w->pred[ins->rd] = p;
        w->pc++;
        break;
    }

    case OP_ISETP_EQ: {
        uint32_t p = w->pred[ins->rd];
        for (uint32_t l = 0; l < WARP_LANES; l++) {
            if (mask & (1u << l)) {
                if (w->vreg[ins->rs1][l] == w->vreg[ins->rs2][l]) p |= (1u << l);
                else p &= ~(1u << l);
            }
        }
        w->pred[ins->rd] = p;
        w->pc++;
        break;
    }

    case OP_ISETP_AND_NZ: {
        uint32_t p = w->pred[ins->rd];
        for (uint32_t l = 0; l < WARP_LANES; l++) {
            if (mask & (1u << l)) {
                if ((w->vreg[ins->rs1][l] & ins->imm) != 0) p |= (1u << l);
                else p &= ~(1u << l);
            }
        }
        w->pred[ins->rd] = p;
        w->pc++;
        break;
    }

    case OP_CVT_F32_I32: {
        /* Quantize to [-2048, 2048] so downstream relaxed_madd is exact in float32 */
        v128_t lo = wasm_i32x4_splat(-2048);
        v128_t hi = wasm_i32x4_splat(2048);
        for (uint32_t c = 0; c < 8; c++) {
            v128_t iv = wasm_v128_load(&w->vreg[ins->rs1][c * 4]);
            iv = wasm_i32x4_max(wasm_i32x4_min(iv, hi), lo);
            v128_t fv = wasm_f32x4_convert_i32x4(iv);
            v128_t m = mask_to_v128(mask, c);
            v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
            wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(fv, oldv, m));
        }
        sm->relaxed_simd_ops += 8;
        w->pc++;
        break;
    }

    case OP_CVT_I32_F32: {
        for (uint32_t c = 0; c < 8; c++) {
            v128_t fv = wasm_v128_load(&w->vreg[ins->rs1][c * 4]);
            v128_t iv = wasm_i32x4_trunc_sat_f32x4(fv);
            v128_t m = mask_to_v128(mask, c);
            v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
            wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(iv, oldv, m));
        }
        sm->relaxed_simd_ops += 8;
        w->pc++;
        break;
    }

    case OP_FFMA: {
        for (uint32_t c = 0; c < 8; c++) {
            v128_t a = wasm_v128_load(&w->vreg[ins->rs1][c * 4]);
            v128_t b = wasm_v128_load(&w->vreg[ins->rs2][c * 4]);
            v128_t d = wasm_v128_load(&w->vreg[ins->rs3][c * 4]);
            v128_t res = wasm_f32x4_relaxed_madd(a, b, d);
            v128_t m = mask_to_v128(mask, c);
            v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
            wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(res, oldv, m));
        }
        sm->relaxed_simd_ops += 16;
        w->pc++;
        break;
    }

    case OP_FNMA: {
        for (uint32_t c = 0; c < 8; c++) {
            v128_t a = wasm_v128_load(&w->vreg[ins->rs1][c * 4]);
            v128_t b = wasm_v128_load(&w->vreg[ins->rs2][c * 4]);
            v128_t d = wasm_v128_load(&w->vreg[ins->rs3][c * 4]);
            v128_t res = wasm_f32x4_relaxed_nmadd(a, b, d);
            v128_t m = mask_to_v128(mask, c);
            v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
            wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(res, oldv, m));
        }
        sm->relaxed_simd_ops += 16;
        w->pc++;
        break;
    }

    case OP_FMAX: {
        for (uint32_t c = 0; c < 8; c++) {
            v128_t a = wasm_v128_load(&w->vreg[ins->rs1][c * 4]);
            v128_t b = wasm_v128_load(&w->vreg[ins->rs2][c * 4]);
            v128_t res = wasm_f32x4_relaxed_max(a, b);
            v128_t m = mask_to_v128(mask, c);
            v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
            wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(res, oldv, m));
        }
        sm->relaxed_simd_ops += 16;
        w->pc++;
        break;
    }

    case OP_SELP: {
        uint32_t pmask = w->pred[ins->rs3];
        for (uint32_t c = 0; c < 8; c++) {
            v128_t a = wasm_v128_load(&w->vreg[ins->rs1][c * 4]);
            v128_t b = wasm_v128_load(&w->vreg[ins->rs2][c * 4]);
            v128_t pm = mask_to_v128(pmask, c);
            v128_t sel = wasm_i32x4_relaxed_laneselect(a, b, pm);
            v128_t am = mask_to_v128(mask, c);
            v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
            wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(sel, oldv, am));
        }
        sm->relaxed_simd_ops += 16;
        w->pc++;
        break;
    }

    case OP_SHFL_XOR: {
        uint32_t xor_mask = (uint32_t)ins->imm & 31u;
        if (xor_mask < 4u) {
            /* Fast intra-128bit chunk lane shuffle using relaxed_swizzle! */
            int8_t swz[16];
            for (uint32_t lane = 0; lane < 4; lane++) {
                uint32_t partner = lane ^ xor_mask;
                for (uint32_t b = 0; b < 4; b++) {
                    swz[lane * 4 + b] = (int8_t)(partner * 4 + b);
                }
            }
            v128_t idx = wasm_v128_load(swz);
            for (uint32_t c = 0; c < 8; c++) {
                v128_t src = wasm_v128_load(&w->vreg[ins->rs1][c * 4]);
                v128_t shuf = wasm_i8x16_relaxed_swizzle(src, idx);
                v128_t am = mask_to_v128(mask, c);
                v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
                wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(shuf, oldv, am));
            }
            sm->relaxed_simd_ops += 16;
        } else {
            for (uint32_t l = 0; l < WARP_LANES; l++) {
                uint32_t src_lane = l ^ xor_mask;
                tmp[l] = w->vreg[ins->rs1][src_lane];
            }
            write_masked_reg(w->vreg[ins->rd], tmp, mask);
        }
        sm->shfl_ops++;
        w->pc++;
        break;
    }

    case OP_BALLOT: {
        int32_t ballot = (int32_t)(mask & w->pred[ins->rs1]);
        v128_t bv = wasm_i32x4_splat(ballot);
        for (uint32_t c = 0; c < 8; c++) {
            v128_t am = mask_to_v128(mask, c);
            v128_t oldv = wasm_v128_load(&w->vreg[ins->rd][c * 4]);
            wasm_v128_store(&w->vreg[ins->rd][c * 4], wasm_i32x4_relaxed_laneselect(bv, oldv, am));
        }
        sm->relaxed_simd_ops += 8;
        w->pc++;
        break;
    }

    case OP_SSY:
        if (w->sp < IPDOM_MAX) {
            w->stack[w->sp++] = (IpdomEntry){
                .reconv_pc = (uint32_t)ins->imm,
                .next_pc = (uint32_t)ins->imm,
                .active_mask = mask,
                .kind = TOKEN_SYNC
            };
            sm->ipdom_pushes++;
        }
        w->pc++;
        break;

    case OP_BRA: {
        uint32_t pmask = w->pred[ins->rs1];
        uint32_t taken = mask & pmask;
        uint32_t not_taken = mask & ~pmask;
        uint32_t target = (uint32_t)ins->imm;

        if (taken == 0) {
            /* Uniform fallthrough */
            w->pc++;
        } else if (not_taken == 0) {
            /* Uniform branch taken */
            w->pc = target;
        } else {
            /* Divergent branch: push fallthrough split onto IPDOM stack, run taken first */
            sm->divergent_branches++;
            if (w->sp < IPDOM_MAX) {
                w->stack[w->sp++] = (IpdomEntry){
                    .reconv_pc = w->pc + 1u,
                    .next_pc = w->pc + 1u,
                    .active_mask = not_taken,
                    .kind = TOKEN_SPLIT
                };
                sm->ipdom_pushes++;
            }
            w->active_mask = taken;
            w->pc = target;
        }
        break;
    }

    case OP_SYNC:
        if (w->sp > 0) {
            IpdomEntry top = w->stack[--w->sp];
            sm->ipdom_pops++;
            w->active_mask = top.active_mask;
            w->pc = top.next_pc;
        } else {
            w->pc++;
        }
        break;

    case OP_LDS:
        shared_mem_load(sm, w, ins->rd, ins->rs1, ins->imm);
        w->pc++;
        break;

    case OP_STS:
        shared_mem_store(sm, w, ins->rs1, ins->rs2, ins->imm);
        w->pc++;
        break;

    case OP_LDG:
        for (uint32_t l = 0; l < WARP_LANES; l++) {
            if (mask & (1u << l)) {
                uint32_t addr = (uint32_t)(w->vreg[ins->rs1][l] + ins->imm) & (GLOBAL_WORDS - 1u);
                w->vreg[ins->rd][l] = (int32_t)sm->global_mem[addr];
            }
        }
        w->pc++;
        break;

    case OP_STG:
        for (uint32_t l = 0; l < WARP_LANES; l++) {
            if (mask & (1u << l)) {
                uint32_t addr = (uint32_t)(w->vreg[ins->rs1][l] + ins->imm) & (GLOBAL_WORDS - 1u);
                sm->global_mem[addr] = (uint32_t)w->vreg[ins->rs2][l];
            }
        }
        w->pc++;
        break;

    case OP_ATOM_ADD:
        for (uint32_t l = 0; l < WARP_LANES; l++) {
            if (mask & (1u << l)) {
                uint32_t addr = (uint32_t)(w->vreg[ins->rs1][l] + ins->imm) & (GLOBAL_WORDS - 1u);
                uint32_t old = sm->global_mem[addr];
                sm->global_mem[addr] = old + (uint32_t)w->vreg[ins->rs2][l];
                w->vreg[ins->rd][l] = (int32_t)old;
                sm->atomic_ops++;
            }
        }
        w->pc++;
        break;

    case OP_BAR_SYNC:
        w->at_barrier = true;
        sm->barrier_events++;
        w->pc++;
        break;

    case OP_RET:
        w->exited = true;
        break;

    default:
        w->pc++;
        break;
    }
}
