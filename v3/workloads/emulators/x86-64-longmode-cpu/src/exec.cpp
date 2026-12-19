#include "exec.hpp"
#include "decoder.hpp"
#include "mmu.hpp"

namespace x64 {

static inline void write_gpr(Cpu& cpu, uint8_t reg, uint64_t val, uint8_t sz) {
    if (sz == 8u) {
        cpu.gpr[reg] = val;
    } else if (sz == 4u) {
        // x86-64 architectural rule: 32-bit writes zero-extend into 64-bit register
        cpu.gpr[reg] = (uint64_t)(uint32_t)val;
    } else if (sz == 2u) {
        cpu.gpr[reg] = (cpu.gpr[reg] & ~0xFFFFULL) | (val & 0xFFFFULL);
    } else {
        cpu.gpr[reg] = (cpu.gpr[reg] & ~0xFFULL) | (val & 0xFFULL);
    }
}

static inline uint64_t read_gpr(const Cpu& cpu, uint8_t reg, uint8_t sz) {
    if (sz == 8u) return cpu.gpr[reg];
    if (sz == 4u) return (uint64_t)(uint32_t)cpu.gpr[reg];
    if (sz == 2u) return cpu.gpr[reg] & 0xFFFFULL;
    return cpu.gpr[reg] & 0xFFULL;
}

static inline bool read_rm(Cpu& cpu, const DecodedInsn& insn, uint64_t next_rip, uint64_t& out) {
    if (!insn.is_mem) {
        out = read_gpr(cpu, insn.rm, insn.op_size);
        return true;
    }
    uint64_t ea = compute_ea(cpu, insn, next_rip);
    if (insn.op_size == 8u) return vmem_read64(cpu, ea, out);
    if (insn.op_size == 4u) {
        uint32_t v = 0;
        if (!vmem_read32(cpu, ea, v)) return false;
        out = (uint64_t)v;
        return true;
    }
    if (insn.op_size == 2u) {
        uint16_t v = 0;
        if (!vmem_read16(cpu, ea, v)) return false;
        out = (uint64_t)v;
        return true;
    }
    uint8_t v = 0;
    if (!vmem_read8(cpu, ea, v)) return false;
    out = (uint64_t)v;
    return true;
}

static inline bool write_rm(Cpu& cpu, const DecodedInsn& insn, uint64_t next_rip, uint64_t val) {
    if (!insn.is_mem) {
        write_gpr(cpu, insn.rm, val, insn.op_size);
        return true;
    }
    uint64_t ea = compute_ea(cpu, insn, next_rip);
    if (insn.op_size == 8u) return vmem_write64(cpu, ea, val);
    if (insn.op_size == 4u) return vmem_write32(cpu, ea, (uint32_t)val);
    if (insn.op_size == 2u) return vmem_write16(cpu, ea, (uint16_t)val);
    return vmem_write8(cpu, ea, (uint8_t)val);
}

static inline uint64_t eval_alu(Cpu& cpu, uint8_t alu_op, uint64_t dst, uint64_t src, bool is64, bool& do_write) {
    do_write = true;
    uint64_t res = 0;
    uint64_t cf = (cpu.rflags & FLAG_CF) ? 1ULL : 0ULL;
    switch (alu_op & 7u) {
        case 0: // ADD
            res = is64 ? (dst + src) : (uint64_t)(uint32_t)(dst + src);
            set_flags_add(cpu, dst, src, res, is64);
            break;
        case 1: // OR
            res = is64 ? (dst | src) : (uint64_t)(uint32_t)(dst | src);
            set_flags_logic(cpu, res, is64);
            break;
        case 2: // ADC
            res = is64 ? (dst + src + cf) : (uint64_t)(uint32_t)(dst + src + cf);
            set_flags_add(cpu, dst, src + cf, res, is64);
            break;
        case 3: // SBB
            res = is64 ? (dst - src - cf) : (uint64_t)(uint32_t)(dst - src - cf);
            set_flags_sub(cpu, dst, src + cf, res, is64);
            break;
        case 4: // AND
            res = is64 ? (dst & src) : (uint64_t)(uint32_t)(dst & src);
            set_flags_logic(cpu, res, is64);
            break;
        case 5: // SUB
            res = is64 ? (dst - src) : (uint64_t)(uint32_t)(dst - src);
            set_flags_sub(cpu, dst, src, res, is64);
            break;
        case 6: // XOR
            res = is64 ? (dst ^ src) : (uint64_t)(uint32_t)(dst ^ src);
            set_flags_logic(cpu, res, is64);
            break;
        case 7: // CMP
            res = is64 ? (dst - src) : (uint64_t)(uint32_t)(dst - src);
            set_flags_sub(cpu, dst, src, res, is64);
            do_write = false;
            break;
    }
    return res;
}

// Demand-paging #PF trap handler: maps missing virtual pages in demand window
static bool handle_page_fault(Cpu& cpu) {
    if (cpu.fault_vector != VEC_PF) return false;
    uint64_t fault_va = cpu.cr2;
    if (fault_va >= cpu.demand_va_base && fault_va < cpu.demand_va_limit) {
        uint64_t page_va = fault_va & ~0xFFFULL;
        uint64_t pa = mmu_alloc_frame(cpu);
        if (pa == 0) return false;
        mmu_map_page(cpu, page_va, pa, PTE_P | PTE_RW | PTE_US | PTE_NX);
        cpu.pf_handled++;
        cpu.fault_pending = false;
        return true; // Restart faulting instruction at cpu.rip
    }
    return false;
}

// ============================================================================
// Tail-Call Threaded x86-64 Execution Handlers (Wasm 3.0 return_call_indirect)
// All handlers and dispatcher share identical signature for [[clang::musttail]].
// ============================================================================

using HandlerFn = uint64_t (*)(Cpu&, DecodedInsn*, uint64_t, uint64_t);

static uint64_t dispatch_next(Cpu& cpu, DecodedInsn* insn_buf, uint64_t unused_rip, uint64_t budget);

static uint64_t handle_alu(Cpu& cpu, DecodedInsn* insn_p, uint64_t next_rip, uint64_t budget) {
    const DecodedInsn& insn = *insn_p;
    bool is64 = (insn.op_size == 8u);
    bool do_write = true;

    if (insn.group == GRP_ALU_RM_R) {
        uint64_t dst = 0;
        if (!read_rm(cpu, insn, next_rip, dst)) {
            [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
        }
        uint64_t src = read_gpr(cpu, insn.reg, insn.op_size);
        uint64_t res = eval_alu(cpu, insn.op, dst, src, is64, do_write);
        if (do_write && !write_rm(cpu, insn, next_rip, res)) {
            [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
        }
    } else if (insn.group == GRP_ALU_R_RM) {
        uint64_t src = 0;
        if (!read_rm(cpu, insn, next_rip, src)) {
            [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
        }
        uint64_t dst = read_gpr(cpu, insn.reg, insn.op_size);
        uint64_t res = eval_alu(cpu, insn.op, dst, src, is64, do_write);
        if (do_write) {
            write_gpr(cpu, insn.reg, res, insn.op_size);
        }
    } else if (insn.group == GRP_ALU_RM_IMM) {
        uint64_t dst = 0;
        if (!read_rm(cpu, insn, next_rip, dst)) {
            [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
        }
        uint64_t src = is64 ? (uint64_t)insn.imm : (uint64_t)(uint32_t)insn.imm;
        uint64_t res = eval_alu(cpu, insn.op, dst, src, is64, do_write);
        if (do_write && !write_rm(cpu, insn, next_rip, res)) {
            [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
        }
    } else { // GRP_TEST_RM_R
        uint64_t dst = 0;
        if (!read_rm(cpu, insn, next_rip, dst)) {
            [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
        }
        uint64_t src = read_gpr(cpu, insn.reg, insn.op_size);
        uint64_t res = is64 ? (dst & src) : (uint64_t)(uint32_t)(dst & src);
        set_flags_logic(cpu, res, is64);
    }

    cpu.rip = next_rip;
    cpu.insns_executed++;
    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget - 1);
}

static uint64_t handle_mov_lea(Cpu& cpu, DecodedInsn* insn_p, uint64_t next_rip, uint64_t budget) {
    const DecodedInsn& insn = *insn_p;
    switch (insn.group) {
        case GRP_MOV_RM_R: {
            uint64_t src = read_gpr(cpu, insn.reg, insn.op_size);
            if (!write_rm(cpu, insn, next_rip, src)) {
                [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
            }
            break;
        }
        case GRP_MOV_R_RM: {
            uint64_t val = 0;
            if (!read_rm(cpu, insn, next_rip, val)) {
                [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
            }
            write_gpr(cpu, insn.reg, val, insn.op_size);
            break;
        }
        case GRP_MOV_R_IMM:
            write_gpr(cpu, insn.reg, (uint64_t)insn.imm, insn.op_size);
            break;
        case GRP_MOV_RM_IMM:
            if (!write_rm(cpu, insn, next_rip, (uint64_t)insn.imm)) {
                [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
            }
            break;
        case GRP_MOVZX: {
            DecodedInsn tmp = insn;
            tmp.op_size = insn.op;
            uint64_t val = 0;
            if (!read_rm(cpu, tmp, next_rip, val)) {
                [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
            }
            write_gpr(cpu, insn.reg, val, insn.op_size);
            break;
        }
        case GRP_MOVSX: {
            DecodedInsn tmp = insn;
            tmp.op_size = insn.op;
            uint64_t val = 0;
            if (!read_rm(cpu, tmp, next_rip, val)) {
                [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
            }
            int64_t sval = (insn.op == 1u) ? (int64_t)(int8_t)val : (int64_t)(int16_t)val;
            write_gpr(cpu, insn.reg, (uint64_t)sval, insn.op_size);
            break;
        }
        case GRP_MOVSXD: {
            DecodedInsn tmp = insn;
            tmp.op_size = 4u;
            uint64_t val = 0;
            if (!read_rm(cpu, tmp, next_rip, val)) {
                [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
            }
            write_gpr(cpu, insn.reg, (uint64_t)(int64_t)(int32_t)val, insn.op_size);
            break;
        }
        case GRP_LEA: {
            uint64_t ea = compute_ea(cpu, insn, next_rip);
            write_gpr(cpu, insn.reg, ea, insn.op_size);
            break;
        }
        default:
            break;
    }

    cpu.rip = next_rip;
    cpu.insns_executed++;
    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget - 1);
}

static uint64_t handle_cmov_setcc(Cpu& cpu, DecodedInsn* insn_p, uint64_t next_rip, uint64_t budget) {
    const DecodedInsn& insn = *insn_p;
    bool cond = eval_cc(cpu.rflags, insn.op);
    if (insn.group == GRP_CMOVCC) {
        uint64_t val = 0;
        if (!read_rm(cpu, insn, next_rip, val)) {
            [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
        }
        if (cond) {
            write_gpr(cpu, insn.reg, val, insn.op_size);
            cpu.cmov_taken++;
        } else {
            if (insn.op_size == 4u) {
                cpu.gpr[insn.reg] = (uint64_t)(uint32_t)cpu.gpr[insn.reg];
            }
            cpu.cmov_not_taken++;
        }
    } else { // GRP_SETCC
        if (!write_rm(cpu, insn, next_rip, cond ? 1ULL : 0ULL)) {
            [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
        }
    }

    cpu.rip = next_rip;
    cpu.insns_executed++;
    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget - 1);
}

static uint64_t handle_shift(Cpu& cpu, DecodedInsn* insn_p, uint64_t next_rip, uint64_t budget) {
    const DecodedInsn& insn = *insn_p;
    bool is64 = (insn.op_size == 8u);
    uint64_t val = 0;
    if (!read_rm(cpu, insn, next_rip, val)) {
        [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
    }

    uint32_t raw_cnt = (insn.op == 0xD1u) ? 1u
                     : (insn.op == 0xD3u) ? (uint32_t)(cpu.gpr[RCX] & 0xFFu)
                     : (uint32_t)(insn.imm & 0xFFu);
    uint32_t mask = is64 ? 63u : 31u;
    uint32_t cnt = raw_cnt & mask;

    uint64_t res = val;
    if (cnt != 0u) {
        switch (insn.subop) {
            case 0: // ROL
                if (is64) res = (val << cnt) | (val >> (64u - cnt));
                else {
                    uint32_t v = (uint32_t)val;
                    res = (uint64_t)((v << cnt) | (v >> (32u - cnt)));
                }
                break;
            case 1: // ROR
                if (is64) res = (val >> cnt) | (val << (64u - cnt));
                else {
                    uint32_t v = (uint32_t)val;
                    res = (uint64_t)((v >> cnt) | (v << (32u - cnt)));
                }
                break;
            case 4: // SHL / SAL
                res = is64 ? (val << cnt) : (uint64_t)(uint32_t)((uint32_t)val << cnt);
                set_flags_zsp(cpu, res, is64);
                break;
            case 5: // SHR
                res = is64 ? (val >> cnt) : (uint64_t)((uint32_t)val >> cnt);
                set_flags_zsp(cpu, res, is64);
                break;
            case 7: // SAR
                res = is64 ? (uint64_t)((int64_t)val >> cnt)
                           : (uint64_t)(uint32_t)((int32_t)val >> cnt);
                set_flags_zsp(cpu, res, is64);
                break;
            default:
                break;
        }
        if (!write_rm(cpu, insn, next_rip, res)) {
            [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
        }
    }

    cpu.rip = next_rip;
    cpu.insns_executed++;
    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget - 1);
}

static inline void umul128(uint64_t a, uint64_t b, uint64_t& lo, uint64_t& hi) {
    uint64_t a0 = (uint32_t)a, a1 = a >> 32;
    uint64_t b0 = (uint32_t)b, b1 = b >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + (uint32_t)p01 + (uint32_t)p10;
    lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
}

static inline void smul128(int64_t a, int64_t b, uint64_t& lo, uint64_t& hi) {
    bool neg = (a < 0) != (b < 0);
    uint64_t ua = a < 0 ? (0ULL - (uint64_t)a) : (uint64_t)a;
    uint64_t ub = b < 0 ? (0ULL - (uint64_t)b) : (uint64_t)b;
    umul128(ua, ub, lo, hi);
    if (neg) {
        lo = ~lo + 1ULL;
        hi = ~hi + (lo == 0ULL ? 1ULL : 0ULL);
    }
}

static inline void udiv128_64(uint64_t hi, uint64_t lo, uint64_t d, uint64_t& q, uint64_t& r) {
    uint64_t rem = hi % d;
    uint64_t quot = 0;
    for (int i = 63; i >= 0; i--) {
        uint64_t bit = (lo >> i) & 1ULL;
        bool overflow = (rem >> 63) != 0;
        rem = (rem << 1) | bit;
        if (overflow || rem >= d) {
            rem -= d;
            quot |= (1ULL << i);
        }
    }
    q = quot;
    r = rem;
}

static inline void sdiv128_64(int64_t hi_s, uint64_t lo, int64_t d_s, uint64_t& q_out, uint64_t& r_out) {
    bool num_neg = (hi_s < 0);
    bool den_neg = (d_s < 0);
    uint64_t uhi = (uint64_t)hi_s;
    uint64_t ulo = lo;
    if (num_neg) {
        ulo = ~ulo + 1ULL;
        uhi = ~uhi + (ulo == 0ULL ? 1ULL : 0ULL);
    }
    uint64_t ud = den_neg ? (0ULL - (uint64_t)d_s) : (uint64_t)d_s;
    uint64_t uq = 0, ur = 0;
    udiv128_64(uhi, ulo, ud, uq, ur);
    q_out = (num_neg != den_neg) ? (0ULL - uq) : uq;
    r_out = num_neg ? (0ULL - ur) : ur;
}

static uint64_t handle_muldiv(Cpu& cpu, DecodedInsn* insn_p, uint64_t next_rip, uint64_t budget) {
    const DecodedInsn& insn = *insn_p;
    bool is64 = (insn.op_size == 8u);
    uint64_t src = 0;
    if (!read_rm(cpu, insn, next_rip, src)) {
        [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
    }

    if (insn.op == 0xAFu) {
        uint64_t dst = read_gpr(cpu, insn.reg, insn.op_size);
        uint64_t res = is64 ? (uint64_t)((int64_t)dst * (int64_t)src)
                            : (uint64_t)(uint32_t)((int32_t)dst * (int32_t)src);
        write_gpr(cpu, insn.reg, res, insn.op_size);
    } else if (insn.op == 0x69u || insn.op == 0x6Bu) {
        uint64_t res = is64 ? (uint64_t)((int64_t)src * insn.imm)
                            : (uint64_t)(uint32_t)((int32_t)src * (int32_t)insn.imm);
        write_gpr(cpu, insn.reg, res, insn.op_size);
    } else if (insn.op == 0xF7u) {
        switch (insn.subop) {
            case 2: // NOT
                if (!write_rm(cpu, insn, next_rip, ~src)) {
                    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
                }
                break;
            case 3: { // NEG
                uint64_t res = is64 ? (0ULL - src) : (uint64_t)(uint32_t)(0u - (uint32_t)src);
                set_flags_sub(cpu, 0, src, res, is64);
                if (!write_rm(cpu, insn, next_rip, res)) {
                    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
                }
                break;
            }
            case 4: { // MUL
                if (is64) {
                    umul128(cpu.gpr[RAX], src, cpu.gpr[RAX], cpu.gpr[RDX]);
                } else {
                    uint64_t p = (uint64_t)(uint32_t)cpu.gpr[RAX] * (uint64_t)(uint32_t)src;
                    cpu.gpr[RAX] = (uint64_t)(uint32_t)p;
                    cpu.gpr[RDX] = (uint64_t)(uint32_t)(p >> 32);
                }
                break;
            }
            case 5: { // IMUL 1-op
                if (is64) {
                    smul128((int64_t)cpu.gpr[RAX], (int64_t)src, cpu.gpr[RAX], cpu.gpr[RDX]);
                } else {
                    int64_t p = (int64_t)(int32_t)cpu.gpr[RAX] * (int64_t)(int32_t)src;
                    cpu.gpr[RAX] = (uint64_t)(uint32_t)p;
                    cpu.gpr[RDX] = (uint64_t)(uint32_t)((uint64_t)p >> 32);
                }
                break;
            }
            case 6: { // DIV
                if (src == 0) {
                    cpu.halted = true;
                    return cpu.insns_executed;
                }
                if (is64) {
                    udiv128_64(cpu.gpr[RDX], cpu.gpr[RAX], src, cpu.gpr[RAX], cpu.gpr[RDX]);
                } else {
                    uint64_t num = ((uint64_t)(uint32_t)cpu.gpr[RDX] << 32) | (uint32_t)cpu.gpr[RAX];
                    uint32_t d = (uint32_t)src;
                    cpu.gpr[RAX] = (uint64_t)(uint32_t)(num / d);
                    cpu.gpr[RDX] = (uint64_t)(uint32_t)(num % d);
                }
                break;
            }
            case 7: { // IDIV
                if (src == 0) {
                    cpu.halted = true;
                    return cpu.insns_executed;
                }
                if (is64) {
                    sdiv128_64((int64_t)cpu.gpr[RDX], cpu.gpr[RAX], (int64_t)src, cpu.gpr[RAX], cpu.gpr[RDX]);
                } else {
                    int64_t num = ((int64_t)(int32_t)cpu.gpr[RDX] << 32) | (uint32_t)cpu.gpr[RAX];
                    int32_t d = (int32_t)src;
                    cpu.gpr[RAX] = (uint64_t)(uint32_t)(int32_t)(num / d);
                    cpu.gpr[RDX] = (uint64_t)(uint32_t)(int32_t)(num % d);
                }
                break;
            }
            default:
                break;
        }
    }

    cpu.rip = next_rip;
    cpu.insns_executed++;
    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget - 1);
}

static uint64_t handle_bitop(Cpu& cpu, DecodedInsn* insn_p, uint64_t next_rip, uint64_t budget) {
    const DecodedInsn& insn = *insn_p;
    bool is64 = (insn.op_size == 8u);
    if (insn.op == 0xC8u) {
        uint64_t v = cpu.gpr[insn.reg];
        if (is64) {
            cpu.gpr[insn.reg] = __builtin_bswap64(v);
        } else {
            cpu.gpr[insn.reg] = (uint64_t)__builtin_bswap32((uint32_t)v);
        }
    } else {
        uint64_t src = 0;
        if (!read_rm(cpu, insn, next_rip, src)) {
            [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
        }
        if (src == 0) {
            cpu.rflags |= FLAG_ZF;
        } else {
            cpu.rflags &= ~FLAG_ZF;
            uint64_t idx = (insn.op == 0xBCu)
                ? (uint64_t)__builtin_ctzll(src)
                : (uint64_t)(63 - __builtin_clzll(src));
            write_gpr(cpu, insn.reg, idx, insn.op_size);
        }
    }

    cpu.rip = next_rip;
    cpu.insns_executed++;
    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget - 1);
}

static uint64_t handle_stack(Cpu& cpu, DecodedInsn* insn_p, uint64_t next_rip, uint64_t budget) {
    const DecodedInsn& insn = *insn_p;
    if (insn.op == 0u) { // PUSH r64
        uint64_t new_rsp = cpu.gpr[RSP] - 8ULL;
        if (!vmem_write64(cpu, new_rsp, cpu.gpr[insn.reg])) {
            [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
        }
        cpu.gpr[RSP] = new_rsp;
    } else { // POP r64
        uint64_t val = 0;
        if (!vmem_read64(cpu, cpu.gpr[RSP], val)) {
            [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
        }
        cpu.gpr[RSP] += 8ULL;
        cpu.gpr[insn.reg] = val;
    }

    cpu.rip = next_rip;
    cpu.insns_executed++;
    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget - 1);
}

static uint64_t handle_branch(Cpu& cpu, DecodedInsn* insn_p, uint64_t next_rip, uint64_t budget) {
    const DecodedInsn& insn = *insn_p;
    uint64_t target = next_rip;
    switch (insn.op) {
        case 0x70u:
        case 0x80u:
            if (eval_cc(cpu.rflags, insn.subop)) {
                target = next_rip + (uint64_t)insn.imm;
            }
            break;
        case 0xE9u:
        case 0xEBu:
            target = next_rip + (uint64_t)insn.imm;
            break;
        case 0xE8u: { // CALL rel32
            uint64_t new_rsp = cpu.gpr[RSP] - 8ULL;
            if (!vmem_write64(cpu, new_rsp, next_rip)) {
                [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
            }
            cpu.gpr[RSP] = new_rsp;
            target = next_rip + (uint64_t)insn.imm;
            break;
        }
        case 0xC3u: { // RET
            uint64_t ret_addr = 0;
            if (!vmem_read64(cpu, cpu.gpr[RSP], ret_addr)) {
                [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
            }
            cpu.gpr[RSP] += 8ULL;
            target = ret_addr;
            break;
        }
        case 0xFFu: {
            bool is64 = (insn.op_size == 8u);
            if (insn.subop == 0u || insn.subop == 1u) {
                uint64_t v = 0;
                if (!read_rm(cpu, insn, next_rip, v)) {
                    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
                }
                uint64_t saved_cf = cpu.rflags & FLAG_CF;
                uint64_t res = (insn.subop == 0u) ? (v + 1ULL) : (v - 1ULL);
                if (insn.subop == 0u) set_flags_add(cpu, v, 1ULL, res, is64);
                else set_flags_sub(cpu, v, 1ULL, res, is64);
                cpu.rflags = (cpu.rflags & ~FLAG_CF) | saved_cf;
                if (!write_rm(cpu, insn, next_rip, res)) {
                    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
                }
            } else if (insn.subop == 2u) {
                DecodedInsn tmp = insn;
                tmp.op_size = 8u;
                uint64_t dst = 0;
                if (!read_rm(cpu, tmp, next_rip, dst)) {
                    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
                }
                uint64_t new_rsp = cpu.gpr[RSP] - 8ULL;
                if (!vmem_write64(cpu, new_rsp, next_rip)) {
                    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
                }
                cpu.gpr[RSP] = new_rsp;
                target = dst;
            } else if (insn.subop == 4u) {
                DecodedInsn tmp = insn;
                tmp.op_size = 8u;
                uint64_t dst = 0;
                if (!read_rm(cpu, tmp, next_rip, dst)) {
                    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
                }
                target = dst;
            }
            break;
        }
        default:
            break;
    }

    cpu.rip = target;
    cpu.insns_executed++;
    [[clang::musttail]] return dispatch_next(cpu, insn_p, target, budget - 1);
}

static uint64_t handle_string(Cpu& cpu, DecodedInsn* insn_p, uint64_t next_rip, uint64_t budget) {
    const DecodedInsn& insn = *insn_p;
    uint64_t step = (insn.op_size == 8u) ? 8ULL : (insn.op_size == 4u ? 4ULL : 1ULL);
    int64_t delta = (cpu.rflags & FLAG_DF) ? -(int64_t)step : (int64_t)step;

    uint64_t reps = insn.has_rep ? cpu.gpr[RCX] : 1ULL;
    while (reps > 0) {
        if (insn.op == 0xA4u || insn.op == 0xA5u) {
            if (step == 8ULL) {
                uint64_t v = 0;
                if (!vmem_read64(cpu, cpu.gpr[RSI], v) || !vmem_write64(cpu, cpu.gpr[RDI], v)) {
                    if (insn.has_rep) cpu.gpr[RCX] = reps;
                    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
                }
            } else {
                uint8_t v = 0;
                if (!vmem_read8(cpu, cpu.gpr[RSI], v) || !vmem_write8(cpu, cpu.gpr[RDI], v)) {
                    if (insn.has_rep) cpu.gpr[RCX] = reps;
                    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
                }
            }
            cpu.gpr[RSI] = (uint64_t)((int64_t)cpu.gpr[RSI] + delta);
            cpu.gpr[RDI] = (uint64_t)((int64_t)cpu.gpr[RDI] + delta);
        } else {
            if (step == 8ULL) {
                if (!vmem_write64(cpu, cpu.gpr[RDI], cpu.gpr[RAX])) {
                    if (insn.has_rep) cpu.gpr[RCX] = reps;
                    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
                }
            } else {
                if (!vmem_write8(cpu, cpu.gpr[RDI], (uint8_t)cpu.gpr[RAX])) {
                    if (insn.has_rep) cpu.gpr[RCX] = reps;
                    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget);
                }
            }
            cpu.gpr[RDI] = (uint64_t)((int64_t)cpu.gpr[RDI] + delta);
        }
        reps--;
        if (insn.has_rep) cpu.gpr[RCX] = reps;
    }

    cpu.rip = next_rip;
    cpu.insns_executed++;
    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget - 1);
}

static uint64_t handle_misc(Cpu& cpu, DecodedInsn* insn_p, uint64_t next_rip, uint64_t budget) {
    const DecodedInsn& insn = *insn_p;
    if (insn.op == 0xF4u) { // HLT
        cpu.rip = next_rip;
        cpu.insns_executed++;
        cpu.halted = true;
        return cpu.insns_executed;
    }
    if (insn.op == 0x99u) { // CQO / CDQ
        if (insn.op_size == 8u) {
            cpu.gpr[RDX] = ((int64_t)cpu.gpr[RAX] < 0) ? ~0ULL : 0ULL;
        } else {
            cpu.gpr[RDX] = ((int32_t)cpu.gpr[RAX] < 0) ? 0xFFFFFFFFULL : 0ULL;
        }
    }
    cpu.rip = next_rip;
    cpu.insns_executed++;
    [[clang::musttail]] return dispatch_next(cpu, insn_p, next_rip, budget - 1);
}

static uint64_t handle_invalid(Cpu& cpu, DecodedInsn*, uint64_t, uint64_t) {
    cpu.fault_pending = true;
    cpu.fault_vector = VEC_UD;
    cpu.halted = true;
    return cpu.insns_executed;
}

static constexpr HandlerFn kGroupHandlers[22] = {
    handle_invalid,    // GRP_INVALID
    handle_alu,        // GRP_ALU_RM_R
    handle_alu,        // GRP_ALU_R_RM
    handle_alu,        // GRP_ALU_RM_IMM
    handle_alu,        // GRP_TEST_RM_R
    handle_mov_lea,    // GRP_MOV_RM_R
    handle_mov_lea,    // GRP_MOV_R_RM
    handle_mov_lea,    // GRP_MOV_R_IMM
    handle_mov_lea,    // GRP_MOV_RM_IMM
    handle_mov_lea,    // GRP_MOVZX
    handle_mov_lea,    // GRP_MOVSX
    handle_mov_lea,    // GRP_MOVSXD
    handle_mov_lea,    // GRP_LEA
    handle_cmov_setcc, // GRP_CMOVCC
    handle_cmov_setcc, // GRP_SETCC
    handle_shift,      // GRP_SHIFT
    handle_muldiv,     // GRP_MULDIV
    handle_bitop,      // GRP_BITOP
    handle_stack,      // GRP_STACK
    handle_branch,     // GRP_BRANCH
    handle_string,     // GRP_STRING
    handle_misc        // GRP_MISC
};

static uint64_t dispatch_next(Cpu& cpu, DecodedInsn* insn_buf, uint64_t, uint64_t budget) {
    if (cpu.fault_pending) {
        if (!handle_page_fault(cpu)) {
            cpu.halted = true;
            return cpu.insns_executed;
        }
    }
    if (cpu.halted || budget == 0) {
        return cpu.insns_executed;
    }

    if (!decode_insn(cpu, cpu.rip, *insn_buf)) {
        if (cpu.fault_pending && handle_page_fault(cpu)) {
            [[clang::musttail]] return dispatch_next(cpu, insn_buf, cpu.rip, budget);
        }
        cpu.halted = true;
        return cpu.insns_executed;
    }

    uint64_t next_rip = cpu.rip + (uint64_t)insn_buf->len;
    HandlerFn fn = kGroupHandlers[(uint8_t)insn_buf->group];
    [[clang::musttail]] return fn(cpu, insn_buf, next_rip, budget);
}

uint64_t cpu_run(Cpu& cpu, uint64_t max_insns) {
    DecodedInsn insn_buf;
    return dispatch_next(cpu, &insn_buf, cpu.rip, max_insns);
}

} // namespace x64
