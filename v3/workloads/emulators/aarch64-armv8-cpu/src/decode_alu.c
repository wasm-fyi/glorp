#include "aarch64.h"

/* Helper: 64-bit / 32-bit Add-with-Carry computing exact ARMv8 PSTATE NZCV flags */
static uint64_t a64_add_with_carry(uint64_t x, uint64_t y, uint64_t carry_in, int sf, int set_flags, uint32_t *nzcv) {
    uint64_t res;
    if (sf) {
        uint64_t sum1 = x + y;
        int c1 = (sum1 < x);
        res = sum1 + carry_in;
        int c2 = (res < sum1);
        if (set_flags) {
            uint32_t f = 0;
            if (res >> 63) f |= NZCV_N;
            if (res == 0ULL) f |= NZCV_Z;
            if (c1 || c2) f |= NZCV_C;
            int sx = (int)(x >> 63), sy = (int)(y >> 63), sr = (int)(res >> 63);
            if ((sx == sy) && (sr != sx)) f |= NZCV_V;
            *nzcv = f;
        }
        return res;
    } else {
        uint32_t x32 = (uint32_t)x, y32 = (uint32_t)y;
        uint64_t sum64 = (uint64_t)x32 + (uint64_t)y32 + (carry_in & 1ULL);
        uint32_t r32 = (uint32_t)sum64;
        if (set_flags) {
            uint32_t f = 0;
            if (r32 >> 31) f |= NZCV_N;
            if (r32 == 0u) f |= NZCV_Z;
            if (sum64 >> 32) f |= NZCV_C;
            int sx = (int)(x32 >> 31), sy = (int)(y32 >> 31), sr = (int)(r32 >> 31);
            if ((sx == sy) && (sr != sx)) f |= NZCV_V;
            *nzcv = f;
        }
        return (uint64_t)r32;
    }
}

static uint64_t a64_ror64(uint64_t v, unsigned amt, int sf) {
    if (sf) {
        amt &= 63u;
        return amt ? ((v >> amt) | (v << (64u - amt))) : v;
    } else {
        uint32_t v32 = (uint32_t)v;
        amt &= 31u;
        return (uint64_t)(amt ? ((v32 >> amt) | (v32 << (32u - amt))) : v32);
    }
}

static uint64_t a64_shift_reg(uint64_t val, uint32_t sh_type, uint32_t amt, int sf) {
    if (!sf) {
        uint32_t v = (uint32_t)val;
        amt &= 31u;
        switch (sh_type) {
            case 0: return (uint64_t)(v << amt);
            case 1: return (uint64_t)(v >> amt);
            case 2: return (uint64_t)((uint32_t)((int32_t)v >> amt));
            default: return a64_ror64(v, amt, 0);
        }
    }
    amt &= 63u;
    switch (sh_type) {
        case 0: return val << amt;
        case 1: return val >> amt;
        case 2: return (uint64_t)((int64_t)val >> amt);
        default: return a64_ror64(val, amt, 1);
    }
}

/* Real ARMv8-A DecodeBitMasks(N, imms, immr) for Logical Immediate instructions */
static uint64_t a64_decode_bitmask(uint32_t N, uint32_t imms, uint32_t immr, int sf) {
    uint32_t comb = (N << 6) | (~imms & 0x3Fu);
    int len = -1;
    for (int i = 6; i >= 1; i--) {
        if ((comb >> i) & 1u) { len = i; break; }
    }
    if (len < 1) return 0ULL;
    uint32_t levels = (1u << len) - 1u;
    uint32_t s = imms & levels;
    uint32_t r = immr & levels;
    uint32_t esize = 1u << len;
    uint64_t welem = (s + 1u == 64u) ? ~0ULL : ((1ULL << (s + 1u)) - 1ULL);
    /* Rotate welem right by r within esize bits */
    if (r != 0u) {
        uint64_t emask = (esize == 64u) ? ~0ULL : ((1ULL << esize) - 1ULL);
        welem = ((welem >> r) | (welem << (esize - r))) & emask;
    }
    /* Replicate across 64 bits */
    uint64_t pattern = welem;
    for (uint32_t rep = esize; rep < 64u; rep <<= 1) {
        pattern |= (pattern << rep);
    }
    return sf ? pattern : (pattern & 0xFFFFFFFFULL);
}

static uint64_t a64_rbit64(uint64_t v) {
    v = ((v >> 1) & 0x5555555555555555ULL) | ((v & 0x5555555555555555ULL) << 1);
    v = ((v >> 2) & 0x3333333333333333ULL) | ((v & 0x3333333333333333ULL) << 2);
    v = ((v >> 4) & 0x0F0F0F0F0F0F0F0FULL) | ((v & 0x0F0F0F0F0F0F0F0FULL) << 4);
    v = ((v >> 8) & 0x00FF00FF00FF00FFULL) | ((v & 0x00FF00FF00FF00FFULL) << 8);
    v = ((v >> 16) & 0x0000FFFF0000FFFFULL) | ((v & 0x0000FFFF0000FFFFULL) << 16);
    return (v >> 32) | (v << 32);
}

static uint64_t a64_bswap64(uint64_t v) {
    return ((v & 0x00000000000000FFULL) << 56) |
           ((v & 0x000000000000FF00ULL) << 40) |
           ((v & 0x0000000000FF0000ULL) << 24) |
           ((v & 0x00000000FF000000ULL) << 8)  |
           ((v & 0x000000FF00000000ULL) >> 8)  |
           ((v & 0x0000FF0000000000ULL) >> 24) |
           ((v & 0x00FF000000000000ULL) >> 40) |
           ((v & 0xFF00000000000000ULL) >> 56);
}

/* ==========================================================================
 * Group 100x: Data Processing — Immediate (ADR/ADRP, ADD/SUB, LOG, MOV, BFM)
 * ========================================================================== */
void a64_exec_dp_imm(AArch64Cpu *cpu, uint32_t insn) {
    uint32_t op1 = (insn >> 23) & 0x7u;
    uint32_t rd  = insn & 31u;
    int sf       = (int)((insn >> 31) & 1u);
    cpu->alu_ops++;

    if ((op1 & 6u) == 0u) {
        /* PC-relative addressing: ADR (op=0) and ADRP (op=1) */
        uint32_t immlo = (insn >> 29) & 3u;
        uint32_t immhi = (insn >> 5) & 0x7FFFFu;
        int64_t imm21  = a64_sext(((uint64_t)immhi << 2) | immlo, 21);
        uint64_t base  = sf ? (cpu->pc & ~4095ULL) : cpu->pc;
        uint64_t off   = sf ? (uint64_t)(imm21 << 12) : (uint64_t)imm21;
        a64_set_x(cpu, rd, base + off);
        return;
    }

    if ((op1 & 6u) == 2u) {
        /* Add / Subtract Immediate (ADD, ADDS, SUB, SUBS / CMP / CMN) */
        int sub_op   = (int)((insn >> 30) & 1u);
        int set_fl   = (int)((insn >> 29) & 1u);
        uint32_t sh  = (insn >> 22) & 1u;
        uint64_t imm = (uint64_t)((insn >> 10) & 0xFFFu) << (sh ? 12u : 0u);
        uint32_t rn  = (insn >> 5) & 31u;
        uint64_t lhs = a64_get_xsp(cpu, rn);
        uint64_t rhs = sub_op ? ~imm : imm;
        uint64_t res = a64_add_with_carry(lhs, rhs, (uint64_t)sub_op, sf, set_fl, &cpu->nzcv);
        if (set_fl) a64_set_x(cpu, rd, res);
        else a64_set_xsp(cpu, rd, res);
        return;
    }

    if (op1 == 4u) {
        /* Logical Immediate (AND, ORR, EOR, ANDS) */
        uint32_t opc  = (insn >> 29) & 3u;
        uint32_t N    = (insn >> 22) & 1u;
        uint32_t immr = (insn >> 16) & 63u;
        uint32_t imms = (insn >> 10) & 63u;
        uint32_t rn   = (insn >> 5) & 31u;
        uint64_t imm  = a64_decode_bitmask(N, imms, immr, sf);
        uint64_t lhs  = a64_get_x(cpu, rn);
        if (!sf) lhs &= 0xFFFFFFFFULL;
        uint64_t res;
        if (opc == 0u) res = lhs & imm;
        else if (opc == 1u) res = lhs | imm;
        else if (opc == 2u) res = lhs ^ imm;
        else {
            res = lhs & imm;
            uint32_t f = 0;
            if (sf ? (res >> 63) : ((res >> 31) & 1u)) f |= NZCV_N;
            if (res == 0ULL) f |= NZCV_Z;
            cpu->nzcv = f;
        }
        if (opc == 3u) a64_set_x(cpu, rd, res);
        else a64_set_xsp(cpu, rd, res);
        return;
    }

    if (op1 == 5u) {
        /* Move Wide Immediate: MOVN (0), MOVZ (2), MOVK (3) */
        uint32_t opc   = (insn >> 29) & 3u;
        uint32_t hw    = (insn >> 21) & 3u;
        uint64_t imm16 = (insn >> 5) & 0xFFFFu;
        unsigned pos   = hw * 16u;
        uint64_t res;
        if (opc == 0u) {
            res = ~(imm16 << pos);
        } else if (opc == 2u) {
            res = imm16 << pos;
        } else {
            uint64_t prev = a64_get_x(cpu, rd);
            res = (prev & ~(0xFFFFULL << pos)) | (imm16 << pos);
        }
        if (!sf) res &= 0xFFFFFFFFULL;
        a64_set_x(cpu, rd, res);
        return;
    }

    if (op1 == 6u) {
        /* Bitfield (UBFM / SBFM / BFM — handles LSL/LSR/ASR/UBFX/SBFX) */
        uint32_t opc  = (insn >> 29) & 3u;
        uint32_t immr = (insn >> 16) & 63u;
        uint32_t imms = (insn >> 10) & 63u;
        uint32_t rn   = (insn >> 5) & 31u;
        uint64_t src  = a64_get_x(cpu, rn);
        if (!sf) src &= 0xFFFFFFFFULL;
        uint64_t rot  = a64_ror64(src, immr, sf);
        uint32_t width = sf ? 64u : 32u;
        uint64_t res;
        if (imms >= immr) {
            uint32_t bits = imms - immr + 1u;
            uint64_t mask = (bits == 64u) ? ~0ULL : ((1ULL << bits) - 1ULL);
            uint64_t field = rot & mask;
            if (opc == 0u) res = (uint64_t)a64_sext(field, bits);
            else res = field;
        } else {
            uint32_t shift = width - immr;
            uint32_t bits = imms + 1u;
            uint64_t mask = (bits == 64u) ? ~0ULL : ((1ULL << bits) - 1ULL);
            res = (src & mask) << shift;
        }
        if (!sf) res &= 0xFFFFFFFFULL;
        a64_set_x(cpu, rd, res);
        return;
    }

    /* op1 == 7: EXTR (ROR immediate when Rn == Rm) */
    uint32_t rm   = (insn >> 16) & 31u;
    uint32_t imms = (insn >> 10) & 63u;
    uint32_t rn   = (insn >> 5) & 31u;
    uint64_t hi   = a64_get_x(cpu, rn);
    uint64_t lo   = a64_get_x(cpu, rm);
    uint64_t res;
    if (sf) {
        res = (imms == 0u) ? lo : ((lo >> imms) | (hi << (64u - imms)));
    } else {
        uint32_t h32 = (uint32_t)hi, l32 = (uint32_t)lo;
        imms &= 31u;
        res = (uint64_t)((imms == 0u) ? l32 : ((l32 >> imms) | (h32 << (32u - imms))));
    }
    a64_set_x(cpu, rd, res);
}

/* ==========================================================================
 * Group x101: Data Processing — Register (ALU, CSEL, DIV, Shift, MADD, BitOps)
 * ========================================================================== */
void a64_exec_dp_reg(AArch64Cpu *cpu, uint32_t insn) {
    int sf       = (int)((insn >> 31) & 1u);
    uint32_t rd  = insn & 31u;
    uint32_t rn  = (insn >> 5) & 31u;
    uint32_t rm  = (insn >> 16) & 31u;
    int bit28    = (int)((insn >> 28) & 1u);
    int bit24    = (int)((insn >> 24) & 1u);
    cpu->alu_ops++;

    if (!bit28 && !bit24) {
        /* Logical (shifted register): AND, BIC, ORR, ORN, EOR, EON, ANDS, BICS */
        uint32_t opc   = (insn >> 29) & 3u;
        uint32_t shift = (insn >> 22) & 3u;
        int inv        = (int)((insn >> 21) & 1u);
        uint32_t imm6  = (insn >> 10) & 63u;
        uint64_t lhs   = a64_get_x(cpu, rn);
        uint64_t rhs   = a64_shift_reg(a64_get_x(cpu, rm), shift, imm6, sf);
        if (inv) rhs = ~rhs;
        if (!sf) { lhs &= 0xFFFFFFFFULL; rhs &= 0xFFFFFFFFULL; }
        uint64_t res;
        if (opc == 0u) res = lhs & rhs;
        else if (opc == 1u) res = lhs | rhs;
        else if (opc == 2u) res = lhs ^ rhs;
        else {
            res = lhs & rhs;
            uint32_t f = 0;
            if (sf ? (res >> 63) : ((res >> 31) & 1u)) f |= NZCV_N;
            if (res == 0ULL) f |= NZCV_Z;
            cpu->nzcv = f;
        }
        a64_set_x(cpu, rd, res);
        return;
    }

    if (!bit28 && bit24) {
        /* Add/Sub (shifted register) */
        int sub_op     = (int)((insn >> 30) & 1u);
        int set_fl     = (int)((insn >> 29) & 1u);
        uint32_t shift = (insn >> 22) & 3u;
        uint32_t imm6  = (insn >> 10) & 63u;
        uint64_t lhs   = a64_get_x(cpu, rn);
        uint64_t rhs   = a64_shift_reg(a64_get_x(cpu, rm), shift, imm6, sf);
        if (sub_op) rhs = ~rhs;
        uint64_t res   = a64_add_with_carry(lhs, rhs, (uint64_t)sub_op, sf, set_fl, &cpu->nzcv);
        a64_set_x(cpu, rd, res);
        return;
    }

    if (bit28 && !bit24) {
        uint32_t op21 = (insn >> 21) & 0x7u;
        if (op21 == 4u) {
            /* Conditional Select: CSEL, CSINC, CSINV, CSNEG */
            int op        = (int)((insn >> 30) & 1u);
            uint32_t cond = (insn >> 12) & 15u;
            int op2       = (int)((insn >> 10) & 1u);
            uint64_t res;
            if (a64_eval_cond(cpu->nzcv, cond)) {
                res = a64_get_x(cpu, rn);
            } else {
                res = a64_get_x(cpu, rm);
                if (op) res = ~res;
                if (op2) res += 1ULL;
            }
            if (!sf) res &= 0xFFFFFFFFULL;
            a64_set_x(cpu, rd, res);
            return;
        }
        if (op21 == 6u) {
            uint32_t op6 = (insn >> 10) & 63u;
            int is_1src  = (int)((insn >> 30) & 1u);
            uint64_t a   = a64_get_x(cpu, rn);
            if (!sf) a &= 0xFFFFFFFFULL;
            if (is_1src) {
                /* Data-processing (1 source): RBIT, REV16, REV32, REV, CLZ */
                uint64_t res = a;
                switch (op6) {
                    case 0x00: res = sf ? a64_rbit64(a) : (a64_rbit64(a) >> 32); break;
                    case 0x01: /* REV16 */
                        res = ((a & 0x00FF00FF00FF00FFULL) << 8) | ((a >> 8) & 0x00FF00FF00FF00FFULL);
                        break;
                    case 0x02: /* REV32 */
                        res = (((a & 0x000000FF000000FFULL) << 24) | ((a & 0x0000FF000000FF00ULL) << 8) |
                               ((a & 0x00FF000000FF0000ULL) >> 8)  | ((a & 0xFF000000FF000000ULL) >> 24));
                        break;
                    case 0x03: res = sf ? a64_bswap64(a) : (a64_bswap64(a) >> 32); break;
                    case 0x04: /* CLZ */
                        if (sf) res = (a == 0ULL) ? 64ULL : (uint64_t)__builtin_clzll(a);
                        else    res = ((uint32_t)a == 0u) ? 32ULL : (uint64_t)__builtin_clz((uint32_t)a);
                        break;
                    default: break;
                }
                if (!sf) res &= 0xFFFFFFFFULL;
                a64_set_x(cpu, rd, res);
                return;
            } else {
                /* Data-processing (2 source): UDIV, SDIV, LSLV, LSRV, ASRV, RORV */
                uint64_t b = a64_get_x(cpu, rm);
                if (!sf) b &= 0xFFFFFFFFULL;
                uint64_t res = 0ULL;
                switch (op6) {
                    case 0x02: /* UDIV */
                        res = (b == 0ULL) ? 0ULL : (a / b);
                        break;
                    case 0x03: /* SDIV */
                        if (sf) {
                            int64_t sa = (int64_t)a, sb = (int64_t)b;
                            if (sb == 0) res = 0ULL;
                            else if (sa == INT64_MIN && sb == -1) res = (uint64_t)INT64_MIN;
                            else res = (uint64_t)(sa / sb);
                        } else {
                            int32_t sa = (int32_t)a, sb = (int32_t)b;
                            if (sb == 0) res = 0ULL;
                            else if (sa == INT32_MIN && sb == -1) res = (uint64_t)(uint32_t)INT32_MIN;
                            else res = (uint64_t)(uint32_t)(sa / sb);
                        }
                        break;
                    case 0x08: res = a64_shift_reg(a, 0, (uint32_t)b, sf); break;
                    case 0x09: res = a64_shift_reg(a, 1, (uint32_t)b, sf); break;
                    case 0x0A: res = a64_shift_reg(a, 2, (uint32_t)b, sf); break;
                    case 0x0B: res = a64_ror64(a, (uint32_t)b, sf); break;
                    default: break;
                }
                if (!sf) res &= 0xFFFFFFFFULL;
                a64_set_x(cpu, rd, res);
                return;
            }
        }
    }

    if (bit28 && bit24) {
        /* Data-processing (3 source): MADD, MSUB, UMULL, SMULL, UMULH */
        uint32_t op31 = (insn >> 21) & 7u;
        int o0        = (int)((insn >> 15) & 1u);
        uint32_t ra   = (insn >> 10) & 31u;
        uint64_t a    = a64_get_x(cpu, rn);
        uint64_t b    = a64_get_x(cpu, rm);
        uint64_t c    = a64_get_x(cpu, ra);
        uint64_t res  = 0ULL;
        if (op31 == 0u) {
            res = o0 ? (c - a * b) : (c + a * b);
            if (!sf) res &= 0xFFFFFFFFULL;
        } else if (op31 == 5u) {
            uint64_t prod = (uint64_t)(uint32_t)a * (uint64_t)(uint32_t)b;
            res = o0 ? (c - prod) : (c + prod);
        } else if (op31 == 6u) {
            uint64_t a_lo = (uint32_t)a, a_hi = a >> 32;
            uint64_t b_lo = (uint32_t)b, b_hi = b >> 32;
            uint64_t p0 = a_lo * b_lo;
            uint64_t p1 = a_lo * b_hi;
            uint64_t p2 = a_hi * b_lo;
            uint64_t p3 = a_hi * b_hi;
            __asm__ volatile("" : "+r"(p0), "+r"(p1));
            uint64_t carry = ((p0 >> 32) + (uint32_t)p1 + (uint32_t)p2) >> 32;
            res = p3 + (p1 >> 32) + (p2 >> 32) + carry;
        }
        a64_set_x(cpu, rd, res);
        return;
    }

    cpu->fault_code = 1;
    cpu->halted = 1;
}
