#include "aarch64.h"

/* ==========================================================================
 * Group 101x: Branches, Exception Generating & System Instructions
 * ========================================================================== */
void a64_exec_branch_sys(AArch64Cpu *cpu, uint32_t insn) {
    uint32_t op0 = (insn >> 26) & 0x3Fu;
    cpu->branch_ops++;

    /* Unconditional Branch Immediate: B (0x05) and BL (0x25) */
    if (op0 == 0x05u || op0 == 0x25u) {
        int64_t off = a64_sext(insn & 0x03FFFFFFu, 26) << 2;
        if (op0 == 0x25u) cpu->x[30] = cpu->pc + 4ULL;
        cpu->pc = (uint64_t)((int64_t)cpu->pc + off);
        return;
    }

    /* Compare & Branch: CBZ / CBNZ (bits [30:25] == 0b011010 = 0x1A) */
    if (((insn >> 25) & 0x3Fu) == 0x1Au) {
        int sf      = (int)((insn >> 31) & 1u);
        int nz      = (int)((insn >> 24) & 1u);
        uint32_t rt = insn & 31u;
        int64_t off = a64_sext((insn >> 5) & 0x7FFFFu, 19) << 2;
        uint64_t v  = a64_get_x(cpu, rt);
        if (!sf) v &= 0xFFFFFFFFULL;
        int taken = nz ? (v != 0ULL) : (v == 0ULL);
        cpu->pc = taken ? (uint64_t)((int64_t)cpu->pc + off) : (cpu->pc + 4ULL);
        return;
    }

    /* Test Bit & Branch: TBZ / TBNZ (bits [30:25] == 0b011011 = 0x1B) */
    if (((insn >> 25) & 0x3Fu) == 0x1Bu) {
        uint32_t b5  = (insn >> 31) & 1u;
        int nz       = (int)((insn >> 24) & 1u);
        uint32_t b40 = (insn >> 19) & 31u;
        uint32_t bit = (b5 << 5) | b40;
        uint32_t rt  = insn & 31u;
        int64_t off  = a64_sext((insn >> 5) & 0x3FFFu, 14) << 2;
        uint64_t v   = a64_get_x(cpu, rt);
        int is_set   = (int)((v >> bit) & 1ULL);
        int taken    = nz ? is_set : !is_set;
        cpu->pc = taken ? (uint64_t)((int64_t)cpu->pc + off) : (cpu->pc + 4ULL);
        return;
    }

    /* Conditional Branch Immediate: B.cond */
    if ((insn & 0xFF000010u) == 0x54000000u) {
        uint32_t cond = insn & 15u;
        int64_t off   = a64_sext((insn >> 5) & 0x7FFFFu, 19) << 2;
        if (a64_eval_cond(cpu->nzcv, cond)) {
            cpu->pc = (uint64_t)((int64_t)cpu->pc + off);
        } else {
            cpu->pc += 4ULL;
        }
        return;
    }

    /* Unconditional Branch Register: BR, BLR, RET */
    if ((insn & 0xFE000000u) == 0xD6000000u) {
        uint32_t opc = (insn >> 21) & 3u;
        uint32_t rn  = (insn >> 5) & 31u;
        uint64_t tgt = a64_get_x(cpu, rn);
        if (opc == 1u) cpu->x[30] = cpu->pc + 4ULL; /* BLR */
        cpu->pc = tgt;
        return;
    }

    /* HLT (0xD4400000 mask) */
    if ((insn & 0xFFE0001Fu) == 0xD4400000u) {
        cpu->halted = 1;
        cpu->pc += 4ULL;
        return;
    }

    /* NOP / Hints */
    if (insn == 0xD503201Fu) {
        cpu->pc += 4ULL;
        return;
    }

    cpu->fault_code = 2;
    cpu->halted = 1;
}

/* ==========================================================================
 * Group x1x0: Loads & Stores (LDP/STP X & Q Pairs, LDR/STR Scalar & Vector)
 * ========================================================================== */
void a64_exec_ldst(AArch64Cpu *cpu, uint32_t insn) {
    uint32_t op1 = (insn >> 27) & 7u;
    int is_simd  = (int)((insn >> 26) & 1u);
    cpu->mem_ops++;

    /* Load/Store Register Pair: LDP / STP (64-bit X pairs & 128-bit Q NEON pairs) */
    if (op1 == 5u) {
        uint32_t opc  = (insn >> 30) & 3u;
        uint32_t mode = (insn >> 23) & 3u; /* 1=post-idx, 2=signed-off, 3=pre-idx */
        int is_load   = (int)((insn >> 22) & 1u);
        int64_t imm7  = a64_sext((insn >> 15) & 0x7Fu, 7);
        uint32_t rt2  = (insn >> 10) & 31u;
        uint32_t rn   = (insn >> 5) & 31u;
        uint32_t rt   = insn & 31u;
        uint64_t base = a64_get_xsp(cpu, rn);

        if (is_simd && opc == 2u) {
            /* 128-bit Q-register pair (LDP Qt1, Qt2 / STP Qt1, Qt2) */
            int64_t off  = imm7 * 16;
            uint64_t ea  = (mode == 1u) ? base : (uint64_t)((int64_t)base + off);
            if (is_load) {
                cpu->v[rt]  = a64_read128(cpu, ea);
                cpu->v[rt2] = a64_read128(cpu, ea + 16ULL);
            } else {
                a64_write128(cpu, ea, cpu->v[rt]);
                a64_write128(cpu, ea + 16ULL, cpu->v[rt2]);
            }
            if (mode == 1u || mode == 3u) {
                a64_set_xsp(cpu, rn, (uint64_t)((int64_t)base + off));
            }
            return;
        } else if (!is_simd && opc == 2u) {
            /* 64-bit X-register pair (LDP Xt1, Xt2 / STP Xt1, Xt2) */
            int64_t off  = imm7 * 8;
            uint64_t ea  = (mode == 1u) ? base : (uint64_t)((int64_t)base + off);
            if (is_load) {
                uint64_t v1 = a64_read64(cpu, ea);
                uint64_t v2 = a64_read64(cpu, ea + 8ULL);
                a64_set_x(cpu, rt, v1);
                a64_set_x(cpu, rt2, v2);
            } else {
                a64_write64(cpu, ea, a64_get_x(cpu, rt));
                a64_write64(cpu, ea + 8ULL, a64_get_x(cpu, rt2));
            }
            if (mode == 1u || mode == 3u) {
                a64_set_xsp(cpu, rn, (uint64_t)((int64_t)base + off));
            }
            return;
        }
    }

    /* Single Register Load / Store (Unsigned Offset, Pre/Post-Index, Register Offset) */
    if (op1 == 7u) {
        uint32_t size = (insn >> 30) & 3u;
        uint32_t opc  = (insn >> 22) & 3u;
        int is_uoff   = (int)((insn >> 24) & 1u);
        uint32_t rn   = (insn >> 5) & 31u;
        uint32_t rt   = insn & 31u;
        uint64_t base = a64_get_xsp(cpu, rn);

        uint32_t scale = size;
        if (is_simd && size == 0u && (opc & 2u)) scale = 4u; /* 128-bit Q load/store */

        uint64_t ea = base;
        int wb = 0;
        uint64_t wb_addr = base;

        if (is_uoff) {
            uint64_t imm12 = (insn >> 10) & 0xFFFu;
            ea = base + (imm12 << scale);
        } else if ((insn >> 21) & 1u) {
            /* Register offset */
            uint32_t rm     = (insn >> 16) & 31u;
            int scaled      = (int)((insn >> 12) & 1u);
            uint64_t idx    = a64_get_x(cpu, rm);
            ea = base + (scaled ? (idx << scale) : idx);
        } else {
            /* Pre-index (11) or Post-index (01) */
            uint32_t mode = (insn >> 10) & 3u;
            int64_t imm9  = a64_sext((insn >> 12) & 0x1FFu, 9);
            wb = (mode == 1u || mode == 3u);
            wb_addr = (uint64_t)((int64_t)base + imm9);
            ea = (mode == 1u) ? base : wb_addr;
        }

        if (is_simd && scale == 4u) {
            if (opc == 3u) cpu->v[rt] = a64_read128(cpu, ea);
            else a64_write128(cpu, ea, cpu->v[rt]);
        } else if (!is_simd) {
            if (size == 3u) {
                if (opc == 1u) a64_set_x(cpu, rt, a64_read64(cpu, ea));
                else a64_write64(cpu, ea, a64_get_x(cpu, rt));
            } else if (size == 2u) {
                if (opc == 1u) a64_set_x(cpu, rt, (uint64_t)a64_read32(cpu, ea));
                else if (opc == 2u) a64_set_x(cpu, rt, (uint64_t)(int64_t)(int32_t)a64_read32(cpu, ea));
                else a64_write32(cpu, ea, (uint32_t)a64_get_x(cpu, rt));
            } else if (size == 0u) {
                uint32_t off = (uint32_t)(ea & A64_RAM_MASK);
                if (opc == 1u) a64_set_x(cpu, rt, (uint64_t)cpu->ram[off]);
                else cpu->ram[off] = (uint8_t)a64_get_x(cpu, rt);
            }
        }
        if (wb) a64_set_xsp(cpu, rn, wb_addr);
        return;
    }

    cpu->fault_code = 3;
    cpu->halted = 1;
}
