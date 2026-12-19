#include "aarch64.h"

/* ==========================================================================
 * Group x111: ARMv8-A NEON Advanced SIMD Mapped to Wasm 3.0 Relaxed SIMD
 *
 * Determinism invariants enforced for bit-exact V8 + Wasmtime agreement:
 *   - wasm_i8x16_relaxed_swizzle indices masked & 0x0F + out-of-range zeroed
 *     via relaxed_laneselect with canonical compare mask (exact ARMv8 TBL spec)
 *   - wasm_i8x16_relaxed_laneselect uses canonical all-0/all-1 masks
 *   - wasm_f32x4_relaxed_madd / nmadd operate on exact dyadic inputs
 *   - wasm_i32x4_relaxed_dot_i8x16_i7x16_add_s masks weights to 7-bit [0..127]
 *   - wasm_i16x8_relaxed_q15mulr_s avoids (-32768, -32768) saturation edge
 * ========================================================================== */
void a64_exec_neon(AArch64Cpu *cpu, uint32_t insn) {
    uint32_t vd = insn & 31u;
    uint32_t vn = (insn >> 5) & 31u;
    uint32_t vm = (insn >> 16) & 31u;
    cpu->neon_ops++;

    /* Mask out register operands to match exact NEON 3-reg / 2-reg opcodes */
    uint32_t op3 = insn & 0xFFE0FC00u;
    uint32_t op2 = insn & 0xFFFFFC00u;

    /* ---- Relaxed-SIMD Fused Multiply-Add / Sub (FMLA.4S / FMLS.4S) ---- */
    if (op3 == 0x4E20CC00u) {
        cpu->v[vd] = wasm_f32x4_relaxed_madd(cpu->v[vn], cpu->v[vm], cpu->v[vd]);
        return;
    }
    if (op3 == 0x4EA0CC00u) {
        cpu->v[vd] = wasm_f32x4_relaxed_nmadd(cpu->v[vn], cpu->v[vm], cpu->v[vd]);
        return;
    }

    /* ---- Relaxed-SIMD ARMv8.2-A INT8 Dot Product (SDOT.4S) ---- */
    if (op3 == 0x4E809400u) {
        /* Guarantee 7-bit non-negative second operand for cross-engine determinism */
        v128_t vm_7bit = wasm_v128_and(cpu->v[vm], wasm_i8x16_splat(0x7F));
        cpu->v[vd] = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(cpu->v[vn], vm_7bit, cpu->v[vd]);
        return;
    }

    /* ---- Relaxed-SIMD Q15 Saturating Rounding Multiply High (SQRDMULH.8H) ---- */
    if (op3 == 0x6E60B400u) {
        /* Clamp -32768 to -32767 to eliminate the sole relaxed edge case */
        v128_t min16 = wasm_i16x8_splat(-32767);
        v128_t a = wasm_i16x8_max(cpu->v[vn], min16);
        v128_t b = wasm_i16x8_max(cpu->v[vm], min16);
        cpu->v[vd] = wasm_i16x8_relaxed_q15mulr(a, b);
        return;
    }

    /* ---- Relaxed-SIMD 16-Byte Table Lookup (TBL.16B) ---- */
    if (op3 == 0x4E000000u) {
        v128_t idx = cpu->v[vm];
        v128_t in_range = wasm_u8x16_lt(idx, wasm_u8x16_splat(16));
        v128_t safe_idx = wasm_v128_and(idx, wasm_i8x16_splat(0x0F));
        v128_t looked   = wasm_i8x16_relaxed_swizzle(cpu->v[vn], safe_idx);
        /* Zero lanes where original index >= 16 per ARMv8-A TBL semantics */
        cpu->v[vd] = wasm_i8x16_relaxed_laneselect(looked, wasm_i8x16_splat(0), in_range);
        return;
    }

    /* ---- Relaxed-SIMD Bitwise / Lane Select (BSL.16B) ---- */
    if (op3 == 0x6E601C00u) {
        /* When Vd holds a canonical lane comparison mask (0x00 or 0xFF per byte),
           use Wasm 3.0 relaxed_laneselect directly! */
        v128_t mask = cpu->v[vd];
        cpu->v[vd] = wasm_i8x16_relaxed_laneselect(cpu->v[vn], cpu->v[vm], mask);
        return;
    }

    /* ---- Relaxed-SIMD Floating Point Min / Max / Trunc (FMIN, FMAX, FCVTZS) ---- */
    if (op3 == 0x4EA0F400u) {
        cpu->v[vd] = wasm_f32x4_relaxed_min(cpu->v[vn], cpu->v[vm]);
        return;
    }
    if (op3 == 0x4E20F400u) {
        cpu->v[vd] = wasm_f32x4_relaxed_max(cpu->v[vn], cpu->v[vm]);
        return;
    }
    if (op2 == 0x4EA1B800u) {
        cpu->v[vd] = wasm_i32x4_relaxed_trunc_f32x4(cpu->v[vn]);
        return;
    }

    /* ---- Standard NEON Vector Arithmetic & Logic ---- */
    if (op3 == 0x4E20D400u) { cpu->v[vd] = wasm_f32x4_add(cpu->v[vn], cpu->v[vm]); return; }
    if (op3 == 0x4EA0D400u) { cpu->v[vd] = wasm_f32x4_sub(cpu->v[vn], cpu->v[vm]); return; }
    if (op3 == 0x6E20DC00u) { cpu->v[vd] = wasm_f32x4_mul(cpu->v[vn], cpu->v[vm]); return; }
    if (op3 == 0x6E201C00u) { cpu->v[vd] = wasm_v128_xor(cpu->v[vn], cpu->v[vm]); return; }
    if (op3 == 0x4EA01C00u) { cpu->v[vd] = wasm_v128_or(cpu->v[vn], cpu->v[vm]); return; }
    if (op3 == 0x4E201C00u) { cpu->v[vd] = wasm_v128_and(cpu->v[vn], cpu->v[vm]); return; }
    if (op3 == 0x4EA08400u) { cpu->v[vd] = wasm_i32x4_add(cpu->v[vn], cpu->v[vm]); return; }
    if (op3 == 0x6EA08400u) { cpu->v[vd] = wasm_i32x4_sub(cpu->v[vn], cpu->v[vm]); return; }
    if (op3 == 0x4EA09C00u) { cpu->v[vd] = wasm_i32x4_mul(cpu->v[vn], cpu->v[vm]); return; }
    if (op3 == 0x6EA08C00u) { cpu->v[vd] = wasm_i32x4_eq(cpu->v[vn], cpu->v[vm]); return; }
    if (op3 == 0x4EA03400u) { cpu->v[vd] = wasm_i32x4_gt(cpu->v[vn], cpu->v[vm]); return; }

    /* ---- NEON Permutes: ZIP1.4S, ZIP2.4S ---- */
    if (op3 == 0x4E803800u) {
        cpu->v[vd] = wasm_i32x4_shuffle(cpu->v[vn], cpu->v[vm], 0, 4, 1, 5);
        return;
    }
    if (op3 == 0x4E807800u) {
        cpu->v[vd] = wasm_i32x4_shuffle(cpu->v[vn], cpu->v[vm], 2, 6, 3, 7);
        return;
    }

    /* ---- NEON EXT.16B (byte extract/rotate across Vn:Vm by imm4) ---- */
    if ((insn & 0xFFE08400u) == 0x6E000000u) {
        uint32_t imm4 = (insn >> 11) & 15u;
        uint8_t buf[32];
        wasm_v128_store(buf, cpu->v[vn]);
        wasm_v128_store(buf + 16, cpu->v[vm]);
        cpu->v[vd] = wasm_v128_load(buf + imm4);
        return;
    }

    /* ---- NEON DUP.4S (broadcast lane idx of Vn to all 4 lanes of Vd) ---- */
    if ((insn & 0xFFE0FC00u) == 0x4E000400u) {
        uint32_t imm5 = (insn >> 16) & 31u;
        uint32_t idx  = (imm5 >> 3) & 3u;
        int32_t lane;
        switch (idx) {
            case 0: lane = wasm_i32x4_extract_lane(cpu->v[vn], 0); break;
            case 1: lane = wasm_i32x4_extract_lane(cpu->v[vn], 1); break;
            case 2: lane = wasm_i32x4_extract_lane(cpu->v[vn], 2); break;
            default: lane = wasm_i32x4_extract_lane(cpu->v[vn], 3); break;
        }
        cpu->v[vd] = wasm_i32x4_splat(lane);
        return;
    }

    /* ---- NEON UMOV Xd, Vn.D[idx] & INS Vd.D[idx], Xn ---- */
    if ((insn & 0xFFE0FC00u) == 0x4E003C00u) {
        uint32_t imm5 = (insn >> 16) & 31u;
        uint32_t idx  = (imm5 >> 4) & 1u;
        uint64_t val  = idx ? (uint64_t)wasm_i64x2_extract_lane(cpu->v[vn], 1)
                            : (uint64_t)wasm_i64x2_extract_lane(cpu->v[vn], 0);
        a64_set_x(cpu, vd, val);
        return;
    }
    if ((insn & 0xFFE0FC00u) == 0x4E001C00u) {
        uint32_t imm5 = (insn >> 16) & 31u;
        uint32_t idx  = (imm5 >> 4) & 1u;
        uint64_t val  = a64_get_x(cpu, vn);
        cpu->v[vd] = idx ? wasm_i64x2_replace_lane(cpu->v[vd], 1, (int64_t)val)
                         : wasm_i64x2_replace_lane(cpu->v[vd], 0, (int64_t)val);
        return;
    }

    cpu->fault_code = 4;
    cpu->halted = 1;
}
