#include "alpha.h"

/* ==========================================================================
 * EV6 Dual-Cluster Integer Issue & Inter-Cluster Bypass Scheduler
 *
 * Models Alpha 21264's duplicated integer register files across Cluster 0 and
 * Cluster 1. Reading an operand produced in the opposite cluster incurs a
 * 1-cycle inter-cluster bypass penalty; dynamic steering selects the cluster
 * with earliest operand+port readiness (with explicit preference tie-break).
 * ========================================================================== */
uint64_t ev6_schedule_int(AlphaEv6Cpu *cpu, uint32_t src_a, uint32_t src_b,
                          uint32_t dst, uint32_t lat, uint32_t pref_cluster) {
    uint64_t r0_a = (src_a == 31u) ? 0ULL : cpu->cluster_reg_ready[0][src_a];
    uint64_t r0_b = (src_b == 31u) ? 0ULL : cpu->cluster_reg_ready[0][src_b];
    uint64_t r1_a = (src_a == 31u) ? 0ULL : cpu->cluster_reg_ready[1][src_a];
    uint64_t r1_b = (src_b == 31u) ? 0ULL : cpu->cluster_reg_ready[1][src_b];

    uint64_t ready0 = (r0_a > r0_b) ? r0_a : r0_b;
    uint64_t ready1 = (r1_a > r1_b) ? r1_a : r1_b;

    uint64_t iss0 = cpu->fetch_cycle;
    if (ready0 > iss0) iss0 = ready0;
    if (cpu->cluster_busy_until[0] > iss0) iss0 = cpu->cluster_busy_until[0];

    uint64_t iss1 = cpu->fetch_cycle;
    if (ready1 > iss1) iss1 = ready1;
    if (cpu->cluster_busy_until[1] > iss1) iss1 = cpu->cluster_busy_until[1];

    uint32_t c;
    if (iss0 < iss1) {
        c = 0u;
    } else if (iss1 < iss0) {
        c = 1u;
    } else {
        c = pref_cluster & 1u;
    }

    uint64_t issue_cyc = (c == 0u) ? iss0 : iss1;

    if (src_a != 31u && cpu->reg_producer_cluster[src_a] != (uint8_t)c &&
        cpu->cluster_reg_ready[c][src_a] > 0ULL) {
        cpu->inter_cluster_bypasses++;
    }
    if (src_b != 31u && src_b != src_a &&
        cpu->reg_producer_cluster[src_b] != (uint8_t)c &&
        cpu->cluster_reg_ready[c][src_b] > 0ULL) {
        cpu->inter_cluster_bypasses++;
    }

    if (c == 0u) cpu->cluster0_ops++;
    else         cpu->cluster1_ops++;

    cpu->cluster_busy_until[c] = issue_cyc + 1ULL;
    uint64_t done = issue_cyc + (uint64_t)lat;
    if (done > cpu->cycle) cpu->cycle = done;

    if (dst != 31u) {
        cpu->cluster_reg_ready[c][dst]      = done;
        cpu->cluster_reg_ready[1u - c][dst] = done + 1ULL; /* 1-cycle cross-cluster bypass */
        cpu->reg_producer_cluster[dst]      = (uint8_t)c;
    }

    cpu->issue_pair_count++;
    if ((cpu->issue_pair_count & 1u) == 0u) {
        cpu->fetch_cycle++;
    }
    return issue_cyc;
}

static inline uint64_t zap_mask(uint64_t val, uint8_t mask) {
    uint64_t keep = 0ULL;
    for (unsigned i = 0; i < 8u; i++) {
        if (((mask >> i) & 1u) == 0u) {
            keep |= (0xFFULL << (i * 8u));
        }
    }
    return val & keep;
}

static inline uint64_t cmpbge_op(uint64_t va, uint64_t vb) {
    uint64_t res = 0ULL;
    for (unsigned i = 0; i < 8u; i++) {
        uint8_t ba = (uint8_t)(va >> (i * 8u));
        uint8_t bb = (uint8_t)(vb >> (i * 8u));
        if (ba >= bb) res |= (1ULL << i);
    }
    return res;
}

static inline uint64_t umulh64(uint64_t a, uint64_t b) {
    uint64_t a0 = (uint32_t)a, a1 = a >> 32;
    uint64_t b0 = (uint32_t)b, b1 = b >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    uint64_t t = p01 + (p00 >> 32);
    uint64_t lo = (uint32_t)t + (uint32_t)p10;
    uint64_t hi = (t >> 32) + (p10 >> 32) + (lo >> 32);
    return p11 + hi;
}

/* ==========================================================================
 * Alpha Integer Operate Decoder (Opcodes 0x10 INTA, 0x11 INTL, 0x12 INTS, 0x13 INTM)
 * ========================================================================== */
void ev6_exec_int(AlphaEv6Cpu *cpu, uint32_t insn, uint64_t next_pc) {
    (void)next_pc;
    uint32_t op       = (insn >> 26) & 0x3Fu;
    uint32_t ra       = (insn >> 21) & 0x1Fu;
    uint32_t lit_flag = (insn >> 12) & 1u;
    uint32_t rb_reg   = lit_flag ? 31u : ((insn >> 16) & 0x1Fu);
    uint32_t func7    = (insn >> 5) & 0x7Fu;
    uint32_t rc       = insn & 0x1Fu;

    uint64_t va = ev6_get_r(cpu, ra);
    uint64_t vb = lit_flag ? (uint64_t)((insn >> 13) & 0xFFu) : ev6_get_r(cpu, rb_reg);
    uint64_t res = 0ULL;
    uint32_t lat = 1u;
    uint32_t pref = (func7 & 1u) ^ (rc & 1u);

    if (op == 0x10u) { /* INTA: Integer Arithmetic & Compare */
        switch (func7) {
            case 0x00u: res = (uint64_t)(int64_t)(int32_t)((uint32_t)va + (uint32_t)vb); break; /* ADDL */
            case 0x02u: res = (uint64_t)(int64_t)(int32_t)((uint32_t)(va * 4ULL) + (uint32_t)vb); break; /* S4ADDL */
            case 0x09u: res = (uint64_t)(int64_t)(int32_t)((uint32_t)va - (uint32_t)vb); break; /* SUBL */
            case 0x0Bu: res = (uint64_t)(int64_t)(int32_t)((uint32_t)(va * 4ULL) - (uint32_t)vb); break; /* S4SUBL */
            case 0x0Fu: res = cmpbge_op(va, vb); break; /* CMPBGE */
            case 0x12u: res = (uint64_t)(int64_t)(int32_t)((uint32_t)(va * 8ULL) + (uint32_t)vb); break; /* S8ADDL */
            case 0x1Bu: res = (uint64_t)(int64_t)(int32_t)((uint32_t)(va * 8ULL) - (uint32_t)vb); break; /* S8SUBL */
            case 0x1Du: res = (va < vb) ? 1ULL : 0ULL; break; /* CMPULT */
            case 0x20u: res = va + vb; break; /* ADDQ */
            case 0x22u: res = (va * 4ULL) + vb; break; /* S4ADDQ */
            case 0x29u: res = va - vb; break; /* SUBQ */
            case 0x2Bu: res = (va * 4ULL) - vb; break; /* S4SUBQ */
            case 0x2Du: res = (va == vb) ? 1ULL : 0ULL; break; /* CMPEQ */
            case 0x32u: res = (va * 8ULL) + vb; break; /* S8ADDQ */
            case 0x3Bu: res = (va * 8ULL) - vb; break; /* S8SUBQ */
            case 0x3Du: res = (va <= vb) ? 1ULL : 0ULL; break; /* CMPULE */
            case 0x4Du: res = ((int64_t)va < (int64_t)vb) ? 1ULL : 0ULL; break; /* CMPLT */
            case 0x6Du: res = ((int64_t)va <= (int64_t)vb) ? 1ULL : 0ULL; break; /* CMPLE */
            default:
                cpu->fault_code = 1;
                cpu->halted = 1;
                return;
        }
    } else if (op == 0x11u) { /* INTL: Logical & Conditional Move */
        uint64_t old_rc = ev6_get_r(cpu, rc);
        switch (func7) {
            case 0x00u: res = va & vb; break; /* AND */
            case 0x08u: res = va & ~vb; break; /* BIC */
            case 0x14u: res = ((va & 1ULL) == 0ULL) ? vb : old_rc; break; /* CMOVLBC */
            case 0x16u: res = ((va & 1ULL) != 0ULL) ? vb : old_rc; break; /* CMOVLBS */
            case 0x20u: res = va | vb; break; /* BIS (MOV when Ra==R31) */
            case 0x24u: res = (va == 0ULL) ? vb : old_rc; break; /* CMOVEQ */
            case 0x26u: res = (va != 0ULL) ? vb : old_rc; break; /* CMOVNE */
            case 0x28u: res = va | ~vb; break; /* ORNOT */
            case 0x40u: res = va ^ vb; break; /* XOR */
            case 0x44u: res = ((int64_t)va < 0) ? vb : old_rc; break; /* CMOVLT */
            case 0x46u: res = ((int64_t)va >= 0) ? vb : old_rc; break; /* CMOVGE */
            case 0x48u: res = va ^ ~vb; break; /* EQV */
            case 0x64u: res = ((int64_t)va <= 0) ? vb : old_rc; break; /* CMOVLE */
            case 0x66u: res = ((int64_t)va > 0) ? vb : old_rc; break; /* CMOVGT */
            default:
                cpu->fault_code = 2;
                cpu->halted = 1;
                return;
        }
    } else if (op == 0x12u) { /* INTS: Shift & Byte Manipulation */
        uint32_t sh = (uint32_t)(vb & 63u);
        uint32_t bpos = (uint32_t)(vb & 7u) * 8u;
        switch (func7) {
            case 0x02u: res = va & ~(0xFFULL << bpos); break; /* MSKBL */
            case 0x06u: res = (va >> bpos) & 0xFFULL; break; /* EXTBL */
            case 0x0Bu: res = (va & 0xFFULL) << bpos; break; /* INSBL */
            case 0x12u: res = va & ~(0xFFFFULL << bpos); break; /* MSKWL */
            case 0x16u: res = (va >> bpos) & 0xFFFFULL; break; /* EXTWL */
            case 0x1Bu: res = (va & 0xFFFFULL) << bpos; break; /* INSWL */
            case 0x22u: res = va & ~(0xFFFFFFFFULL << bpos); break; /* MSKLL */
            case 0x26u: res = (va >> bpos) & 0xFFFFFFFFULL; break; /* EXTLL */
            case 0x2Bu: res = (va & 0xFFFFFFFFULL) << bpos; break; /* INSLL */
            case 0x30u: res = zap_mask(va, (uint8_t)vb); break; /* ZAP */
            case 0x31u: res = zap_mask(va, (uint8_t)~vb); break; /* ZAPNOT */
            case 0x32u: res = (bpos == 0u) ? 0ULL : (va & ((1ULL << bpos) - 1ULL)); break; /* MSKQL */
            case 0x34u: res = va >> sh; break; /* SRL */
            case 0x36u: res = va >> bpos; break; /* EXTQL */
            case 0x39u: res = va << sh; break; /* SLL */
            case 0x3Bu: res = va << bpos; break; /* INSQL */
            case 0x3Cu: res = (uint64_t)((int64_t)va >> sh); break; /* SRA */
            case 0x57u: res = (bpos == 0u) ? 0ULL : ((va & 0xFFFFULL) >> (64u - bpos)); break; /* INSWH */
            case 0x67u: res = (bpos == 0u) ? 0ULL : ((va & 0xFFFFFFFFULL) >> (64u - bpos)); break; /* INSLH */
            case 0x77u: res = (bpos == 0u) ? 0ULL : (va >> (64u - bpos)); break; /* INSQH */
            case 0x7Au: res = (bpos == 0u) ? 0ULL : (va << (64u - bpos)); break; /* EXTQH */
            default:
                cpu->fault_code = 3;
                cpu->halted = 1;
                return;
        }
    } else { /* 0x13 INTM: Integer Multiply (EV6 7-cycle pipelined multiplier on Cluster 1) */
        lat = 7u;
        pref = 1u;
        switch (func7) {
            case 0x00u: res = (uint64_t)(int64_t)(int32_t)((uint32_t)va * (uint32_t)vb); break; /* MULL */
            case 0x20u: res = va * vb; break; /* MULQ */
            case 0x30u: res = umulh64(va, vb); break; /* UMULH */
            default:
                cpu->fault_code = 4;
                cpu->halted = 1;
                return;
        }
    }

    ev6_schedule_int(cpu, ra, rb_reg, rc, lat, pref);
    ev6_set_r(cpu, rc, res);
}

/* ==========================================================================
 * Alpha Branch & Jump Decoder (0x1A JMP/JSR/RET, 0x30-0x3F Branches)
 * ========================================================================== */
void ev6_exec_branch(AlphaEv6Cpu *cpu, uint32_t insn, uint64_t next_pc) {
    uint32_t op = (insn >> 26) & 0x3Fu;
    uint32_t ra = (insn >> 21) & 0x1Fu;
    cpu->branch_ops++;

    if (op == 0x1Au) { /* JMP / JSR / RET / JSR_COROUTINE */
        uint32_t rb = (insn >> 16) & 0x1Fu;
        uint64_t target = ev6_get_r(cpu, rb) & ~3ULL;
        uint64_t iss = ev6_schedule_int(cpu, rb, 31u, ra, 1u, 0u);
        ev6_set_r(cpu, ra, next_pc);
        cpu->pc = target;
        if (iss + 2ULL > cpu->fetch_cycle) cpu->fetch_cycle = iss + 2ULL;
        return;
    }

    int64_t disp = ev6_sext(insn & 0x1FFFFFu, 21) << 2;
    uint64_t target = (uint64_t)((int64_t)next_pc + disp);

    if (op == 0x30u || op == 0x34u) { /* BR / BSR */
        uint64_t iss = ev6_schedule_int(cpu, 31u, 31u, ra, 1u, 0u);
        ev6_set_r(cpu, ra, next_pc);
        cpu->pc = target;
        if (iss + 1ULL > cpu->fetch_cycle) cpu->fetch_cycle = iss + 1ULL;
        return;
    }

    uint64_t va = ev6_get_r(cpu, ra);
    int take = 0;
    switch (op) {
        case 0x38u: take = ((va & 1ULL) == 0ULL); break; /* BLBC */
        case 0x39u: take = (va == 0ULL); break;           /* BEQ */
        case 0x3Au: take = ((int64_t)va < 0); break;      /* BLT */
        case 0x3Bu: take = ((int64_t)va <= 0); break;     /* BLE */
        case 0x3Cu: take = ((va & 1ULL) != 0ULL); break; /* BLBS */
        case 0x3Du: take = (va != 0ULL); break;           /* BNE */
        case 0x3Eu: take = ((int64_t)va >= 0); break;     /* BGE */
        case 0x3Fu: take = ((int64_t)va > 0); break;      /* BGT */
        default:
            cpu->fault_code = 5;
            cpu->halted = 1;
            return;
    }

    uint64_t iss = ev6_schedule_int(cpu, ra, 31u, 31u, 1u, 0u);
    if (take) {
        cpu->pc = target;
        if (iss + 1ULL > cpu->fetch_cycle) cpu->fetch_cycle = iss + 1ULL;
    } else {
        cpu->pc = next_pc;
    }
}
