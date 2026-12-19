#include "vu0.hpp"
#include <math.h>

static inline float extract_f32_lane(v128_t v, uint8_t lane) {
    switch (lane & 3u) {
        case 0: return wasm_f32x4_extract_lane(v, 0);
        case 1: return wasm_f32x4_extract_lane(v, 1);
        case 2: return wasm_f32x4_extract_lane(v, 2);
        default: return wasm_f32x4_extract_lane(v, 3);
    }
}

static inline int16_t sign_ext11(uint32_t v) {
    int32_t s = (int32_t)(v & 0x7FFu);
    if (s & 0x400) s |= ~0x7FF;
    return (int16_t)s;
}

static inline uint32_t vu_qword_addr(uint16_t base_vi, int16_t imm11) {
    uint32_t qidx = (uint32_t)((int32_t)(int16_t)base_vi + (int32_t)imm11) & 1023u;
    return qidx << 4;
}

static inline void vu0_write_vi(VU0State *vu, uint8_t reg, uint16_t val) {
    if (reg == 0 || reg >= 16) return;
    vu->vi[reg] = val;
}

void vu0_exec_lower(
    VU0State *vu,
    uint32_t inst,
    uint32_t pc_cur,
    const v128_t *vf_snap,
    const uint16_t *vi_snap
) {
    uint8_t op = (uint8_t)((inst >> 26) & 63u);
    if (op == LO_NOP) return;

    vu->lower_ops++;
    uint8_t id = (uint8_t)((inst >> 21) & 31u);
    uint8_t is = (uint8_t)((inst >> 16) & 31u);
    uint8_t it = (uint8_t)((inst >> 11) & 31u);
    int16_t imm11 = sign_ext11(inst);

    switch (op) {
        case LO_LOI:
            vu->i_reg = vu->loi_imm[pc_cur];
            break;
        case LO_LQ: {
            uint32_t addr = vu_qword_addr(vi_snap[is & 15u], imm11);
            if (it != 0) vu->vf[it] = wasm_v128_load(vu->vu_mem + addr);
            vu->mem_qwords_rw++;
            break;
        }
        case LO_SQ: {
            uint32_t addr = vu_qword_addr(vi_snap[it & 15u], imm11);
            wasm_v128_store(vu->vu_mem + addr, vf_snap[is]);
            vu->mem_qwords_rw++;
            break;
        }
        case LO_LQI: {
            uint32_t addr = vu_qword_addr(vi_snap[is & 15u], 0);
            if (it != 0) vu->vf[it] = wasm_v128_load(vu->vu_mem + addr);
            vu0_write_vi(vu, is & 15u, (uint16_t)(vi_snap[is & 15u] + 1u));
            vu->mem_qwords_rw++;
            break;
        }
        case LO_SQI: {
            uint32_t addr = vu_qword_addr(vi_snap[it & 15u], 0);
            wasm_v128_store(vu->vu_mem + addr, vf_snap[is]);
            vu0_write_vi(vu, it & 15u, (uint16_t)(vi_snap[it & 15u] + 1u));
            vu->mem_qwords_rw++;
            break;
        }
        case LO_LQD: {
            uint16_t next_is = (uint16_t)(vi_snap[is & 15u] - 1u);
            vu0_write_vi(vu, is & 15u, next_is);
            uint32_t addr = vu_qword_addr(next_is, 0);
            if (it != 0) vu->vf[it] = wasm_v128_load(vu->vu_mem + addr);
            vu->mem_qwords_rw++;
            break;
        }
        case LO_SQD: {
            uint16_t next_it = (uint16_t)(vi_snap[it & 15u] - 1u);
            vu0_write_vi(vu, it & 15u, next_it);
            uint32_t addr = vu_qword_addr(next_it, 0);
            wasm_v128_store(vu->vu_mem + addr, vf_snap[is]);
            vu->mem_qwords_rw++;
            break;
        }
        case LO_IADD:
            vu0_write_vi(vu, id & 15u, (uint16_t)(vi_snap[is & 15u] + vi_snap[it & 15u]));
            break;
        case LO_IADDI:
            vu0_write_vi(vu, it & 15u, (uint16_t)((int32_t)(int16_t)vi_snap[is & 15u] + (int32_t)imm11));
            break;
        case LO_ISUB:
            vu0_write_vi(vu, id & 15u, (uint16_t)(vi_snap[is & 15u] - vi_snap[it & 15u]));
            break;
        case LO_IAND:
            vu0_write_vi(vu, id & 15u, (uint16_t)(vi_snap[is & 15u] & vi_snap[it & 15u]));
            break;
        case LO_IOR:
            vu0_write_vi(vu, id & 15u, (uint16_t)(vi_snap[is & 15u] | vi_snap[it & 15u]));
            break;
        case LO_MOVE:
            if (it != 0) vu->vf[it] = vf_snap[is];
            break;
        case LO_MR32: {
            /* Rotate right by 32 bits: (y, z, w, x) */
            if (it != 0) {
                v128_t perm = wasm_i8x16_const(4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 0, 1, 2, 3);
                vu->vf[it] = wasm_i8x16_relaxed_swizzle(vf_snap[is], perm);
            }
            break;
        }
        case LO_MFIR: {
            if (it != 0) {
                int32_t sval = (int32_t)(int16_t)vi_snap[is & 15u];
                vu->vf[it] = wasm_i32x4_splat(sval);
            }
            break;
        }
        case LO_MTIR: {
            uint8_t lane = id & 3u;
            uint32_t raw = 0;
            switch (lane) {
                case 0: raw = (uint32_t)wasm_i32x4_extract_lane(vf_snap[is], 0); break;
                case 1: raw = (uint32_t)wasm_i32x4_extract_lane(vf_snap[is], 1); break;
                case 2: raw = (uint32_t)wasm_i32x4_extract_lane(vf_snap[is], 2); break;
                default: raw = (uint32_t)wasm_i32x4_extract_lane(vf_snap[is], 3); break;
            }
            vu0_write_vi(vu, it & 15u, (uint16_t)(raw & 0xFFFFu));
            break;
        }
        case LO_DIV: {
            float num = extract_f32_lane(vf_snap[is], id & 3u);
            float den = extract_f32_lane(vf_snap[it], (id >> 2) & 3u);
            vu->q_reg = (den != 0.0f) ? (num / den) : 0.0f;
            break;
        }
        case LO_SQRT: {
            float v = extract_f32_lane(vf_snap[it], id & 3u);
            vu->q_reg = (v > 0.0f) ? __builtin_sqrtf(v) : 0.0f;
            break;
        }
        case LO_RSQRT: {
            float num = extract_f32_lane(vf_snap[is], id & 3u);
            float den = extract_f32_lane(vf_snap[it], (id >> 2) & 3u);
            vu->q_reg = (den > 0.0f) ? (num / __builtin_sqrtf(den)) : 0.0f;
            break;
        }
        case LO_B:
            vu->branch_pending = true;
            vu->branch_target = (uint16_t)((int32_t)pc_cur + 1 + (int32_t)imm11);
            vu->branches_taken++;
            break;
        case LO_BAL:
            vu0_write_vi(vu, it & 15u, (uint16_t)(pc_cur + 1u));
            vu->branch_pending = true;
            vu->branch_target = (uint16_t)((int32_t)pc_cur + 1 + (int32_t)imm11);
            vu->branches_taken++;
            break;
        case LO_JR:
            vu->branch_pending = true;
            vu->branch_target = vi_snap[is & 15u];
            vu->branches_taken++;
            break;
        case LO_JALR:
            vu0_write_vi(vu, it & 15u, (uint16_t)(pc_cur + 1u));
            vu->branch_pending = true;
            vu->branch_target = vi_snap[is & 15u];
            vu->branches_taken++;
            break;
        case LO_IBEQ:
            if (vi_snap[is & 15u] == vi_snap[it & 15u]) {
                vu->branch_pending = true;
                vu->branch_target = (uint16_t)((int32_t)pc_cur + 1 + (int32_t)imm11);
                vu->branches_taken++;
            }
            break;
        case LO_IBNE:
            if (vi_snap[is & 15u] != vi_snap[it & 15u]) {
                vu->branch_pending = true;
                vu->branch_target = (uint16_t)((int32_t)pc_cur + 1 + (int32_t)imm11);
                vu->branches_taken++;
            }
            break;
        case LO_IBLTZ:
            if ((int16_t)vi_snap[is & 15u] < 0) {
                vu->branch_pending = true;
                vu->branch_target = (uint16_t)((int32_t)pc_cur + 1 + (int32_t)imm11);
                vu->branches_taken++;
            }
            break;
        case LO_IBGTZ:
            if ((int16_t)vi_snap[is & 15u] > 0) {
                vu->branch_pending = true;
                vu->branch_target = (uint16_t)((int32_t)pc_cur + 1 + (int32_t)imm11);
                vu->branches_taken++;
            }
            break;
        case LO_FCAND: {
            uint32_t mask24 = ((uint32_t)id << 16) | (uint32_t)(inst & 0xFFFFu);
            vu0_write_vi(vu, 1, ((vu->clip_flags & mask24) != 0) ? 1u : 0u);
            break;
        }
        case LO_FCEQ: {
            uint32_t mask24 = ((uint32_t)id << 16) | (uint32_t)(inst & 0xFFFFu);
            vu0_write_vi(vu, 1, ((vu->clip_flags & 0xFFFFFFu) == mask24) ? 1u : 0u);
            break;
        }
        case LO_FCGET:
            vu0_write_vi(vu, it & 15u, (uint16_t)(vu->clip_flags & 0x0FFFu));
            break;
        case LO_HALT:
            vu->halted = true;
            break;
        default:
            break;
    }
}
