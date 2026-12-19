#include "alpha.h"

/* ==========================================================================
 * Alpha 21264 EV6 MVI (Motion Video Instructions) + 128-bit Vector Extensions
 * Mapped to Wasm 3.0 Relaxed-SIMD with Strict Cross-Engine Determinism
 * ========================================================================== */
void ev6_exec_mvi(AlphaEv6Cpu *cpu, uint32_t insn) {
    uint32_t va     = (insn >> 21) & 0x1Fu;
    uint32_t vb     = (insn >> 16) & 0x1Fu;
    uint32_t func11 = (insn >> 5)  & 0x7FFu;
    uint32_t vc     = insn & 0x1Fu;
    cpu->mvi_ops++;

    /* GPR <-> Vector lane bridge instructions */
    if (func11 == MVI_GPR_TO_V) {
        uint64_t g0 = ev6_get_r(cpu, va);
        uint64_t g1 = ev6_get_r(cpu, vb);
        ev6_schedule_int(cpu, va, vb, 31u, 2u, 1u);
        if (vc != 31u) {
            cpu->v[vc] = wasm_i64x2_make((int64_t)g0, (int64_t)g1);
        }
        return;
    }
    if (func11 == MVI_V_TO_GPR) {
        v128_t vec = (va == 31u) ? wasm_i64x2_splat(0) : cpu->v[va];
        uint64_t lane = (vb & 1u) ? (uint64_t)wasm_i64x2_extract_lane(vec, 1)
                                  : (uint64_t)wasm_i64x2_extract_lane(vec, 0);
        ev6_schedule_int(cpu, 31u, 31u, vc, 3u, 0u);
        ev6_set_r(cpu, vc, lane);
        return;
    }

    v128_t a = (va == 31u) ? wasm_i32x4_splat(0) : cpu->v[va];
    v128_t b = (vb == 31u) ? wasm_i32x4_splat(0) : cpu->v[vb];
    v128_t c = (vc == 31u) ? wasm_i32x4_splat(0) : cpu->v[vc];
    v128_t out = c;

    switch (func11) {
        /* Standard EV6 MVI byte min/max & pixel error (PERR -> GPR) */
        case MVI_MINUB8:
            out = wasm_u8x16_min(a, b);
            break;
        case MVI_MAXUB8:
            out = wasm_u8x16_max(a, b);
            break;
        case MVI_PERR: {
            v128_t diff = wasm_i8x16_sub(wasm_u8x16_max(a, b), wasm_u8x16_min(a, b));
            v128_t ones = wasm_i8x16_splat(1);
            v128_t psum = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(diff, ones, wasm_i32x4_splat(0));
            uint64_t sad = (uint64_t)(uint32_t)wasm_i32x4_extract_lane(psum, 0) +
                           (uint64_t)(uint32_t)wasm_i32x4_extract_lane(psum, 1) +
                           (uint64_t)(uint32_t)wasm_i32x4_extract_lane(psum, 2) +
                           (uint64_t)(uint32_t)wasm_i32x4_extract_lane(psum, 3);
            ev6_schedule_int(cpu, 31u, 31u, vc, 3u, 0u);
            ev6_set_r(cpu, vc, sad);
            return;
        }

        /* Wasm 3.0 Relaxed-SIMD Fused Multiply-Add / Negated Multiply-Add (dyadic floats) */
        case MVI_VEC_MADD:
            out = wasm_f32x4_relaxed_madd(a, b, c);
            break;
        case MVI_VEC_NMADD:
            out = wasm_f32x4_relaxed_nmadd(a, b, c);
            break;

        /* Wasm 3.0 Relaxed-SIMD INT8xINT7 -> INT32 Dot Product */
        case MVI_VEC_DOT7: {
            v128_t b7 = wasm_v128_and(b, wasm_i8x16_splat(0x7F));
            out = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(a, b7, c);
            break;
        }

        /* Wasm 3.0 Relaxed-SIMD 16-Byte Swizzle + Out-of-Range Masking */
        case MVI_VEC_PERM: {
            v128_t in_range = wasm_u8x16_lt(b, wasm_u8x16_splat(16));
            v128_t safe_idx = wasm_v128_and(b, wasm_i8x16_splat(0x0F));
            v128_t swiz     = wasm_i8x16_relaxed_swizzle(a, safe_idx);
            out = wasm_i8x16_relaxed_laneselect(swiz, wasm_i8x16_splat(0), in_range);
            break;
        }

        /* Wasm 3.0 Relaxed-SIMD Canonical Lane Select (Vc holds all-0/all-1 mask) */
        case MVI_VEC_SEL:
            out = wasm_i8x16_relaxed_laneselect(a, b, c);
            break;

        /* Wasm 3.0 Relaxed-SIMD Q15 Rounding Multiply High (clamp -32768 edge) */
        case MVI_VEC_Q15M: {
            v128_t min16 = wasm_i16x8_splat(-32767);
            v128_t ca = wasm_i16x8_max(a, min16);
            v128_t cb = wasm_i16x8_max(b, min16);
            out = wasm_i16x8_relaxed_q15mulr(ca, cb);
            break;
        }

        /* Wasm 3.0 Relaxed-SIMD FP Min / Max */
        case MVI_VEC_FMIN:
            out = wasm_f32x4_relaxed_min(a, b);
            break;
        case MVI_VEC_FMAX:
            out = wasm_f32x4_relaxed_max(a, b);
            break;

        case MVI_VEC_ADD32:
            out = wasm_i32x4_add(a, b);
            break;

        case MVI_VEC_CMPGT:
            out = wasm_i8x16_gt(a, b);
            break;

        default:
            cpu->fault_code = 6;
            cpu->halted = 1;
            return;
    }

    if (vc != 31u) cpu->v[vc] = out;
    cpu->cycle += 1ULL;
}
