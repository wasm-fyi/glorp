#include "m68k.h"

static uint32_t decode_size2(uint32_t bits) {
    if (bits == 0) return SZ_B;
    if (bits == 1) return SZ_W;
    return SZ_L;
}

static void exec_group0(M68K *cpu, uint16_t op) {
    uint32_t mode = (op >> 3) & 7u;
    uint32_t reg  = op & 7u;

    // Dynamic bit ops (Dn) & MOVEP: 0000 rrr 1 xx mmm rrr
    if ((op & 0x0100u) != 0) {
        if (mode == 1u) {
            // MOVEP
            uint32_t dreg = (op >> 9) & 7u;
            uint32_t opm  = (op >> 6) & 7u;
            int16_t disp  = (int16_t)m68k_fetch16(cpu);
            uint32_t addr = (cpu->a[reg] + (uint32_t)(int32_t)disp) & 0x00FFFFFFu;
            if (opm == 4u) { // MOVEP.W (d,An),Dn
                uint16_t v = ((uint16_t)m68k_read8(cpu, addr) << 8) | m68k_read8(cpu, addr + 2u);
                cpu->d[dreg] = (cpu->d[dreg] & 0xFFFF0000u) | v;
            } else if (opm == 5u) { // MOVEP.L (d,An),Dn
                uint32_t v = ((uint32_t)m68k_read8(cpu, addr) << 24) |
                             ((uint32_t)m68k_read8(cpu, addr + 2u) << 16) |
                             ((uint32_t)m68k_read8(cpu, addr + 4u) << 8) |
                             m68k_read8(cpu, addr + 6u);
                cpu->d[dreg] = v;
            } else if (opm == 6u) { // MOVEP.W Dn,(d,An)
                m68k_write8(cpu, addr, (uint8_t)(cpu->d[dreg] >> 8));
                m68k_write8(cpu, addr + 2u, (uint8_t)(cpu->d[dreg] & 0xFFu));
            } else if (opm == 7u) { // MOVEP.L Dn,(d,An)
                m68k_write8(cpu, addr, (uint8_t)(cpu->d[dreg] >> 24));
                m68k_write8(cpu, addr + 2u, (uint8_t)(cpu->d[dreg] >> 16));
                m68k_write8(cpu, addr + 4u, (uint8_t)(cpu->d[dreg] >> 8));
                m68k_write8(cpu, addr + 6u, (uint8_t)(cpu->d[dreg] & 0xFFu));
            }
            cpu->cycles += 16u;
            return;
        }
        // Dynamic BTST/BCHG/BCLR/BSET Dn,<ea>
        uint32_t bit = cpu->d[(op >> 9) & 7u];
        uint32_t sub = (op >> 6) & 3u;
        uint32_t sz  = (mode == 0u) ? SZ_L : SZ_B;
        bit &= (mode == 0u) ? 31u : 7u;
        M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, sz);
        uint32_t v = m68k_ea_read(cpu, &ea, sz);
        if ((v & (1u << bit)) == 0) cpu->sr |= SR_Z; else cpu->sr &= (uint16_t)~SR_Z;
        if (sub == 1u) m68k_ea_write(cpu, &ea, sz, v ^ (1u << bit));
        else if (sub == 2u) m68k_ea_write(cpu, &ea, sz, v & ~(1u << bit));
        else if (sub == 3u) m68k_ea_write(cpu, &ea, sz, v | (1u << bit));
        cpu->cycles += 8u;
        return;
    }

    uint32_t top = (op >> 8) & 0xFu;
    if (top == 0x8u) {
        // Static BTST/BCHG/BCLR/BSET #imm,<ea>
        uint32_t bit = m68k_fetch16(cpu);
        uint32_t sub = (op >> 6) & 3u;
        uint32_t sz  = (mode == 0u) ? SZ_L : SZ_B;
        bit &= (mode == 0u) ? 31u : 7u;
        M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, sz);
        uint32_t v = m68k_ea_read(cpu, &ea, sz);
        if ((v & (1u << bit)) == 0) cpu->sr |= SR_Z; else cpu->sr &= (uint16_t)~SR_Z;
        if (sub == 1u) m68k_ea_write(cpu, &ea, sz, v ^ (1u << bit));
        else if (sub == 2u) m68k_ea_write(cpu, &ea, sz, v & ~(1u << bit));
        else if (sub == 3u) m68k_ea_write(cpu, &ea, sz, v | (1u << bit));
        cpu->cycles += 10u;
        return;
    }

    // Immediate to CCR / SR (ORI/ANDI/EORI to CCR/SR)
    if (mode == 7u && reg == 4u && (top == 0u || top == 2u || top == 0xAu)) {
        uint32_t sz_bits = (op >> 6) & 3u;
        uint16_t imm = m68k_fetch16(cpu);
        if (sz_bits == 0u) { // CCR
            uint16_t ccr = cpu->sr & SR_CCR;
            if (top == 0u) ccr |= (imm & SR_CCR);
            else if (top == 2u) ccr &= (imm & SR_CCR);
            else ccr ^= (imm & SR_CCR);
            cpu->sr = (uint16_t)((cpu->sr & ~SR_CCR) | ccr);
        } else { // SR (privileged!)
            if ((cpu->sr & SR_S) == 0) {
                cpu->pc -= 4u;
                m68k_exception(cpu, VEC_PRIVILEGE);
                return;
            }
            uint16_t nsr = cpu->sr;
            if (top == 0u) nsr |= imm;
            else if (top == 2u) nsr &= imm;
            else nsr ^= imm;
            m68k_set_sr(cpu, nsr);
        }
        cpu->cycles += 20u;
        return;
    }

    // ORI(0), ANDI(2), SUBI(4), ADDI(6), EORI(A), CMPI(C)
    uint32_t sz = decode_size2((op >> 6) & 3u);
    uint32_t imm = (sz == SZ_L) ? m68k_fetch32(cpu) : (m68k_fetch16(cpu) & ((sz == SZ_B) ? 0xFFu : 0xFFFFu));
    M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, sz);
    uint32_t dst = m68k_ea_read(cpu, &ea, sz);
    uint32_t res = dst;
    switch (top) {
    case 0x0u: res = dst | imm; m68k_set_nz(cpu, res, sz); m68k_ea_write(cpu, &ea, sz, res); break;
    case 0x2u: res = dst & imm; m68k_set_nz(cpu, res, sz); m68k_ea_write(cpu, &ea, sz, res); break;
    case 0x4u: res = m68k_sub(cpu, dst, imm, sz, 0, 1); m68k_ea_write(cpu, &ea, sz, res); break;
    case 0x6u: res = m68k_add(cpu, dst, imm, sz, 0); m68k_ea_write(cpu, &ea, sz, res); break;
    case 0xAu: res = dst ^ imm; m68k_set_nz(cpu, res, sz); m68k_ea_write(cpu, &ea, sz, res); break;
    case 0xCu: (void)m68k_sub(cpu, dst, imm, sz, 0, 0); break;
    default:
        cpu->pc -= 2u;
        m68k_exception(cpu, VEC_ILLEGAL);
        return;
    }
    cpu->cycles += 8u;
}

static void exec_move(M68K *cpu, uint16_t op, uint32_t sz) {
    uint32_t src_mode = (op >> 3) & 7u;
    uint32_t src_reg  = op & 7u;
    uint32_t dst_mode = (op >> 6) & 7u;
    uint32_t dst_reg  = (op >> 9) & 7u;

    M68K_EA src = m68k_resolve_ea(cpu, src_mode, src_reg, sz);
    uint32_t val = m68k_ea_read(cpu, &src, sz);

    if (dst_mode == 1u) {
        // MOVEA (does NOT affect flags; sign-extends word!)
        cpu->a[dst_reg] = (sz == SZ_W) ? (uint32_t)(int32_t)(int16_t)(val & 0xFFFFu) : val;
    } else {
        M68K_EA dst = m68k_resolve_ea(cpu, dst_mode, dst_reg, sz);
        m68k_ea_write(cpu, &dst, sz, val);
        m68k_set_nz(cpu, val, sz);
    }
    cpu->cycles += 4u;
}

static void exec_movem(M68K *cpu, uint16_t op) {
    cpu->movem_count++;
    int dr = (op >> 10) & 1; // 0=reg->mem, 1=mem->reg
    uint32_t sz = ((op >> 6) & 1u) ? SZ_L : SZ_W;
    uint32_t mode = (op >> 3) & 7u;
    uint32_t reg  = op & 7u;
    uint16_t mask = m68k_fetch16(cpu);

    if (dr == 0) {
        // Register to memory
        if (mode == 4u) {
            // -(An): pre-decrement mode uses REVERSED bitmask (bit 0=A7 .. bit 7=A0, bit 8=D7 .. bit 15=D0)
            uint32_t addr = cpu->a[reg];
            for (uint32_t i = 0; i < 16u; i++) {
                if (mask & (1u << i)) {
                    uint32_t r = 15u - i;
                    addr = (addr - sz) & 0x00FFFFFFu;
                    uint32_t val = (r < 8u) ? cpu->d[r] : cpu->a[r - 8u];
                    if (sz == SZ_W) m68k_write16(cpu, addr, (uint16_t)val);
                    else m68k_write32(cpu, addr, val);
                    cpu->cycles += 4u;
                }
            }
            cpu->a[reg] = addr;
        } else {
            M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, sz);
            uint32_t addr = ea.addr;
            for (uint32_t i = 0; i < 16u; i++) {
                if (mask & (1u << i)) {
                    uint32_t val = (i < 8u) ? cpu->d[i] : cpu->a[i - 8u];
                    if (sz == SZ_W) m68k_write16(cpu, addr, (uint16_t)val);
                    else m68k_write32(cpu, addr, val);
                    addr = (addr + sz) & 0x00FFFFFFu;
                    cpu->cycles += 4u;
                }
            }
        }
    } else {
        // Memory to register
        uint32_t addr;
        if (mode == 3u) {
            addr = cpu->a[reg];
        } else {
            M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, sz);
            addr = ea.addr;
        }
        for (uint32_t i = 0; i < 16u; i++) {
            if (mask & (1u << i)) {
                uint32_t val;
                if (sz == SZ_W) {
                    val = (uint32_t)(int32_t)(int16_t)m68k_read16(cpu, addr);
                } else {
                    val = m68k_read32(cpu, addr);
                }
                addr = (addr + sz) & 0x00FFFFFFu;
                if (i < 8u) cpu->d[i] = val;
                else cpu->a[i - 8u] = val;
                cpu->cycles += 4u;
            }
        }
        if (mode == 3u) {
            cpu->a[reg] = addr;
        }
    }
    cpu->cycles += 8u;
}

static void exec_group4(M68K *cpu, uint16_t op) {
    uint32_t mode = (op >> 3) & 7u;
    uint32_t reg  = op & 7u;

    // LEA <ea>,An: 0100 rrr 111 mmm rrr
    if ((op & 0x01C0u) == 0x01C0u) {
        uint32_t areg = (op >> 9) & 7u;
        cpu->a[areg] = m68k_ea_addr(cpu, mode, reg);
        cpu->cycles += 4u;
        return;
    }

    // CHK.W <ea>,Dn: 0100 rrr 110 mmm rrr
    if ((op & 0x01C0u) == 0x0180u) {
        uint32_t dreg = (op >> 9) & 7u;
        M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, SZ_W);
        int16_t bound = (int16_t)m68k_ea_read(cpu, &ea, SZ_W);
        int16_t val = (int16_t)(cpu->d[dreg] & 0xFFFFu);
        if (val < 0) {
            cpu->sr |= SR_N;
            m68k_exception(cpu, VEC_CHK);
        } else if (val > bound) {
            cpu->sr &= (uint16_t)~SR_N;
            m68k_exception(cpu, VEC_CHK);
        }
        cpu->cycles += 10u;
        return;
    }

    // MOVEM: 0100 1x00 1x mmm rrr
    if ((op & 0xFB80u) == 0x4880u && mode >= 2u) {
        exec_movem(cpu, op);
        return;
    }

    // Fixed 0x4E40..0x4E7F control instructions
    if ((op & 0xFFF0u) == 0x4E40u) { // TRAP #vector
        cpu->trap_count++;
        m68k_exception(cpu, VEC_TRAP_BASE + (op & 0xFu));
        return;
    }
    if ((op & 0xFFF8u) == 0x4E50u) { // LINK An,#d16
        int16_t disp = (int16_t)m68k_fetch16(cpu);
        m68k_push32(cpu, cpu->a[reg]);
        cpu->a[reg] = cpu->a[7];
        cpu->a[7] = (cpu->a[7] + (uint32_t)(int32_t)disp) & 0x00FFFFFFu;
        cpu->cycles += 16u;
        return;
    }
    if ((op & 0xFFF8u) == 0x4E58u) { // UNLK An
        cpu->a[7] = cpu->a[reg];
        cpu->a[reg] = m68k_pop32(cpu);
        cpu->cycles += 12u;
        return;
    }
    if ((op & 0xFFF0u) == 0x4E60u) { // MOVE USP
        if ((cpu->sr & SR_S) == 0) {
            cpu->pc -= 2u;
            m68k_exception(cpu, VEC_PRIVILEGE);
            return;
        }
        if (op & 8u) cpu->a[reg] = cpu->usp;
        else cpu->usp = cpu->a[reg];
        cpu->cycles += 4u;
        return;
    }
    if (op == 0x4E71u) { cpu->cycles += 4u; return; } // NOP
    if (op == 0x4E72u) { // STOP #imm (privileged -> halt cleanly)
        uint16_t imm = m68k_fetch16(cpu);
        m68k_set_sr(cpu, imm);
        cpu->halted = 1;
        return;
    }
    if (op == 0x4E73u) { // RTE (privileged: pops SR + PC from SSP, switching back to USP if SR.S=0!)
        if ((cpu->sr & SR_S) == 0) {
            cpu->pc -= 2u;
            m68k_exception(cpu, VEC_PRIVILEGE);
            return;
        }
        uint16_t nsr = m68k_pop16(cpu);
        uint32_t npc = m68k_pop32(cpu) & 0x00FFFFFFu;
        m68k_set_sr(cpu, nsr);
        cpu->pc = npc;
        cpu->cycles += 20u;
        return;
    }
    if (op == 0x4E75u) { // RTS
        cpu->pc = m68k_pop32(cpu) & 0x00FFFFFFu;
        cpu->cycles += 16u;
        return;
    }
    if (op == 0x4E76u) { // TRAPV
        if (cpu->sr & SR_V) m68k_exception(cpu, VEC_TRAPV);
        cpu->cycles += 4u;
        return;
    }
    if (op == 0x4E77u) { // RTR
        uint16_t ccr = m68k_pop16(cpu) & SR_CCR;
        cpu->sr = (uint16_t)((cpu->sr & ~SR_CCR) | ccr);
        cpu->pc = m68k_pop32(cpu) & 0x00FFFFFFu;
        cpu->cycles += 20u;
        return;
    }

    // JSR (0x4E80) / JMP (0x4EC0)
    if ((op & 0xFFC0u) == 0x4E80u) {
        uint32_t target = m68k_ea_addr(cpu, mode, reg);
        m68k_push32(cpu, cpu->pc);
        cpu->pc = target;
        cpu->cycles += 16u;
        return;
    }
    if ((op & 0xFFC0u) == 0x4EC0u) {
        cpu->pc = m68k_ea_addr(cpu, mode, reg);
        cpu->cycles += 8u;
        return;
    }

    // SWAP Dn (0x4840..0x4847) / PEA (0x4840..0x487F mode!=0)
    if ((op & 0xFFC0u) == 0x4840u) {
        if (mode == 0u) {
            uint32_t v = cpu->d[reg];
            v = (v >> 16) | (v << 16);
            cpu->d[reg] = v;
            m68k_set_nz(cpu, v, SZ_L);
            cpu->cycles += 4u;
        } else {
            uint32_t addr = m68k_ea_addr(cpu, mode, reg);
            m68k_push32(cpu, addr);
            cpu->cycles += 12u;
        }
        return;
    }

    // EXT.W (0x4880..0x4887) / EXT.L (0x48C0..0x48C7)
    if ((op & 0xFFF8u) == 0x4880u) {
        int16_t v = (int16_t)(int8_t)(cpu->d[reg] & 0xFFu);
        cpu->d[reg] = (cpu->d[reg] & 0xFFFF0000u) | (uint16_t)v;
        m68k_set_nz(cpu, (uint16_t)v, SZ_W);
        cpu->cycles += 4u;
        return;
    }
    if ((op & 0xFFF8u) == 0x48C0u) {
        int32_t v = (int32_t)(int16_t)(cpu->d[reg] & 0xFFFFu);
        cpu->d[reg] = (uint32_t)v;
        m68k_set_nz(cpu, (uint32_t)v, SZ_L);
        cpu->cycles += 4u;
        return;
    }

    // NBCD <ea> (0x4800..0x483F)
    if ((op & 0xFFC0u) == 0x4800u) {
        M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, SZ_B);
        uint8_t v = (uint8_t)m68k_ea_read(cpu, &ea, SZ_B);
        uint8_t res = m68k_sbcd(cpu, 0u, v);
        m68k_ea_write(cpu, &ea, SZ_B, res);
        cpu->cycles += 6u;
        return;
    }

    // MOVE from SR (0x40C0), MOVE to CCR (0x44C0), MOVE to SR (0x46C0)
    if ((op & 0xFFC0u) == 0x40C0u) {
        M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, SZ_W);
        m68k_ea_write(cpu, &ea, SZ_W, cpu->sr);
        cpu->cycles += 6u;
        return;
    }
    if ((op & 0xFFC0u) == 0x44C0u) {
        M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, SZ_W);
        uint16_t v = (uint16_t)m68k_ea_read(cpu, &ea, SZ_W) & SR_CCR;
        cpu->sr = (uint16_t)((cpu->sr & ~SR_CCR) | v);
        cpu->cycles += 12u;
        return;
    }
    if ((op & 0xFFC0u) == 0x46C0u) {
        if ((cpu->sr & SR_S) == 0) {
            cpu->pc -= 2u;
            m68k_exception(cpu, VEC_PRIVILEGE);
            return;
        }
        M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, SZ_W);
        uint16_t v = (uint16_t)m68k_ea_read(cpu, &ea, SZ_W);
        m68k_set_sr(cpu, v);
        cpu->cycles += 12u;
        return;
    }

    // TAS (0x4AC0)
    if ((op & 0xFFC0u) == 0x4AC0u) {
        M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, SZ_B);
        uint8_t v = (uint8_t)m68k_ea_read(cpu, &ea, SZ_B);
        m68k_set_nz(cpu, v, SZ_B);
        m68k_ea_write(cpu, &ea, SZ_B, v | 0x80u);
        cpu->cycles += 14u;
        return;
    }

    // NEGX (0x4000), CLR (0x4200), NEG (0x4400), NOT (0x4600), TST (0x4A00)
    uint32_t sub = (op >> 8) & 0xFu;
    uint32_t sz  = decode_size2((op >> 6) & 3u);
    M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, sz);
    uint32_t v = m68k_ea_read(cpu, &ea, sz);
    switch (sub) {
    case 0x0u: m68k_ea_write(cpu, &ea, sz, m68k_sub(cpu, 0, v, sz, 1, 1)); break; // NEGX
    case 0x2u: m68k_ea_write(cpu, &ea, sz, 0); m68k_set_nz(cpu, 0, sz); break;     // CLR
    case 0x4u: m68k_ea_write(cpu, &ea, sz, m68k_sub(cpu, 0, v, sz, 0, 1)); break; // NEG
    case 0x6u: v = ~v; m68k_ea_write(cpu, &ea, sz, v); m68k_set_nz(cpu, v, sz); break; // NOT
    case 0xAu: m68k_set_nz(cpu, v, sz); break;                                     // TST
    default:
        cpu->pc -= 2u;
        m68k_exception(cpu, VEC_ILLEGAL);
        return;
    }
    cpu->cycles += 4u;
}

static void exec_group5(M68K *cpu, uint16_t op) {
    uint32_t mode = (op >> 3) & 7u;
    uint32_t reg  = op & 7u;
    uint32_t sz_bits = (op >> 6) & 3u;

    if (sz_bits == 3u) {
        uint32_t cc = (op >> 8) & 0xFu;
        if (mode == 1u) {
            // DBcc Dn,disp16
            uint32_t base_pc = cpu->pc;
            int16_t disp = (int16_t)m68k_fetch16(cpu);
            if (!m68k_cond(cpu, cc)) {
                uint16_t cnt = (uint16_t)((cpu->d[reg] & 0xFFFFu) - 1u);
                cpu->d[reg] = (cpu->d[reg] & 0xFFFF0000u) | cnt;
                if (cnt != 0xFFFFu) {
                    cpu->pc = (base_pc + (uint32_t)(int32_t)disp) & 0x00FFFFFFu;
                }
            }
            cpu->cycles += 10u;
        } else {
            // Scc <ea>
            M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, SZ_B);
            m68k_ea_write(cpu, &ea, SZ_B, m68k_cond(cpu, cc) ? 0xFFu : 0x00u);
            cpu->cycles += 6u;
        }
        return;
    }

    // ADDQ / SUBQ #1..8, <ea>
    uint32_t data = (op >> 9) & 7u;
    if (data == 0) data = 8u;
    int is_sub = (op >> 8) & 1;
    uint32_t sz = decode_size2(sz_bits);
    if (mode == 1u) {
        // Address register: always 32-bit, no flags!
        cpu->a[reg] = is_sub ? (cpu->a[reg] - data) : (cpu->a[reg] + data);
    } else {
        M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, sz);
        uint32_t v = m68k_ea_read(cpu, &ea, sz);
        uint32_t res = is_sub ? m68k_sub(cpu, v, data, sz, 0, 1) : m68k_add(cpu, v, data, sz, 0);
        m68k_ea_write(cpu, &ea, sz, res);
    }
    cpu->cycles += 4u;
}

static void exec_group6(M68K *cpu, uint16_t op) {
    // BRA (0), BSR (1), Bcc (2..F)
    uint32_t cc = (op >> 8) & 0xFu;
    uint32_t base_pc = cpu->pc;
    int32_t disp = (int8_t)(op & 0xFFu);
    if (disp == 0) {
        disp = (int16_t)m68k_fetch16(cpu);
    }
    if (cc == 1u) {
        // BSR
        m68k_push32(cpu, cpu->pc);
        cpu->pc = (base_pc + (uint32_t)disp) & 0x00FFFFFFu;
        cpu->cycles += 18u;
    } else if (cc == 0u || m68k_cond(cpu, cc)) {
        cpu->pc = (base_pc + (uint32_t)disp) & 0x00FFFFFFu;
        cpu->cycles += 10u;
    } else {
        cpu->cycles += 8u;
    }
}

static void exec_group8(M68K *cpu, uint16_t op) {
    uint32_t rx   = (op >> 9) & 7u;
    uint32_t opm  = (op >> 6) & 7u;
    uint32_t mode = (op >> 3) & 7u;
    uint32_t ry   = op & 7u;

    // SBCD: 1000 xxx 10000 m yyy
    if ((op & 0x01F0u) == 0x0100u) {
        if (op & 8u) {
            cpu->a[ry] = (cpu->a[ry] - ((ry == 7u) ? 2u : 1u)) & 0x00FFFFFFu;
            cpu->a[rx] = (cpu->a[rx] - ((rx == 7u) ? 2u : 1u)) & 0x00FFFFFFu;
            uint8_t s = m68k_read8(cpu, cpu->a[ry]);
            uint8_t d = m68k_read8(cpu, cpu->a[rx]);
            m68k_write8(cpu, cpu->a[rx], m68k_sbcd(cpu, d, s));
            cpu->cycles += 18u;
        } else {
            uint8_t res = m68k_sbcd(cpu, (uint8_t)cpu->d[rx], (uint8_t)cpu->d[ry]);
            cpu->d[rx] = (cpu->d[rx] & 0xFFFFFF00u) | res;
            cpu->cycles += 6u;
        }
        return;
    }

    // DIVU (opm==3) / DIVS (opm==7)
    if (opm == 3u || opm == 7u) {
        M68K_EA ea = m68k_resolve_ea(cpu, mode, ry, SZ_W);
        uint16_t divisor = (uint16_t)m68k_ea_read(cpu, &ea, SZ_W);
        if (divisor == 0) {
            m68k_exception(cpu, VEC_ZERO_DIV);
            return;
        }
        cpu->sr &= (uint16_t)~(SR_N | SR_Z | SR_V | SR_C);
        if (opm == 3u) { // DIVU
            uint32_t q = cpu->d[rx] / divisor;
            uint32_t r = cpu->d[rx] % divisor;
            if (q > 0xFFFFu) {
                cpu->sr |= SR_V;
            } else {
                cpu->d[rx] = (r << 16) | (q & 0xFFFFu);
                if (q == 0) cpu->sr |= SR_Z;
                if (q & 0x8000u) cpu->sr |= SR_N;
            }
        } else { // DIVS
            int32_t dividend = (int32_t)cpu->d[rx];
            int16_t sdiv = (int16_t)divisor;
            int32_t q = dividend / sdiv;
            int32_t r = dividend % sdiv;
            if (q < -32768 || q > 32767) {
                cpu->sr |= SR_V;
            } else {
                cpu->d[rx] = (((uint32_t)(uint16_t)r) << 16) | ((uint16_t)q);
                if (q == 0) cpu->sr |= SR_Z;
                if (q < 0) cpu->sr |= SR_N;
            }
        }
        cpu->cycles += 140u;
        return;
    }

    // OR
    uint32_t sz = decode_size2(opm & 3u);
    M68K_EA ea = m68k_resolve_ea(cpu, mode, ry, sz);
    uint32_t v = m68k_ea_read(cpu, &ea, sz);
    if (opm < 3u) {
        uint32_t res = (cpu->d[rx] | v);
        M68K_EA dst = {0, (uint8_t)rx, 0};
        m68k_ea_write(cpu, &dst, sz, res);
        m68k_set_nz(cpu, res, sz);
    } else {
        uint32_t res = v | cpu->d[rx];
        m68k_ea_write(cpu, &ea, sz, res);
        m68k_set_nz(cpu, res, sz);
    }
    cpu->cycles += 6u;
}

static void exec_group9_D(M68K *cpu, uint16_t op, int is_add) {
    uint32_t rx   = (op >> 9) & 7u;
    uint32_t opm  = (op >> 6) & 7u;
    uint32_t mode = (op >> 3) & 7u;
    uint32_t ry   = op & 7u;

    // ADDA / SUBA (opm == 3 or 7)
    if (opm == 3u || opm == 7u) {
        uint32_t sz = (opm == 3u) ? SZ_W : SZ_L;
        M68K_EA ea = m68k_resolve_ea(cpu, mode, ry, sz);
        uint32_t v = m68k_ea_read(cpu, &ea, sz);
        if (sz == SZ_W) v = (uint32_t)(int32_t)(int16_t)(v & 0xFFFFu);
        cpu->a[rx] = is_add ? (cpu->a[rx] + v) : (cpu->a[rx] - v);
        cpu->cycles += 8u;
        return;
    }

    // ADDX / SUBX: opm in {4,5,6} and mode in {0,1}
    if (opm >= 4u && mode <= 1u) {
        uint32_t sz = decode_size2(opm & 3u);
        if (mode == 0u) {
            M68K_EA dst = {0, (uint8_t)rx, 0};
            uint32_t res = is_add
                ? m68k_add(cpu, cpu->d[rx], cpu->d[ry], sz, 1)
                : m68k_sub(cpu, cpu->d[rx], cpu->d[ry], sz, 1, 1);
            m68k_ea_write(cpu, &dst, sz, res);
        } else {
            uint32_t st_y = (sz == SZ_B && ry == 7u) ? 2u : sz;
            uint32_t st_x = (sz == SZ_B && rx == 7u) ? 2u : sz;
            cpu->a[ry] = (cpu->a[ry] - st_y) & 0x00FFFFFFu;
            cpu->a[rx] = (cpu->a[rx] - st_x) & 0x00FFFFFFu;
            M68K_EA sy = {2, (uint8_t)ry, cpu->a[ry]};
            M68K_EA dx = {2, (uint8_t)rx, cpu->a[rx]};
            uint32_t sv = m68k_ea_read(cpu, &sy, sz);
            uint32_t dv = m68k_ea_read(cpu, &dx, sz);
            uint32_t res = is_add
                ? m68k_add(cpu, dv, sv, sz, 1)
                : m68k_sub(cpu, dv, sv, sz, 1, 1);
            m68k_ea_write(cpu, &dx, sz, res);
        }
        cpu->cycles += 8u;
        return;
    }

    // ADD / SUB
    uint32_t sz = decode_size2(opm & 3u);
    M68K_EA ea = m68k_resolve_ea(cpu, mode, ry, sz);
    uint32_t v = m68k_ea_read(cpu, &ea, sz);
    if (opm < 3u) {
        uint32_t res = is_add
            ? m68k_add(cpu, cpu->d[rx], v, sz, 0)
            : m68k_sub(cpu, cpu->d[rx], v, sz, 0, 1);
        M68K_EA dst = {0, (uint8_t)rx, 0};
        m68k_ea_write(cpu, &dst, sz, res);
    } else {
        uint32_t res = is_add
            ? m68k_add(cpu, v, cpu->d[rx], sz, 0)
            : m68k_sub(cpu, v, cpu->d[rx], sz, 0, 1);
        m68k_ea_write(cpu, &ea, sz, res);
    }
    cpu->cycles += 6u;
}

static void exec_groupB(M68K *cpu, uint16_t op) {
    uint32_t rx   = (op >> 9) & 7u;
    uint32_t opm  = (op >> 6) & 7u;
    uint32_t mode = (op >> 3) & 7u;
    uint32_t ry   = op & 7u;

    // CMPA (opm == 3 or 7)
    if (opm == 3u || opm == 7u) {
        uint32_t sz = (opm == 3u) ? SZ_W : SZ_L;
        M68K_EA ea = m68k_resolve_ea(cpu, mode, ry, sz);
        uint32_t v = m68k_ea_read(cpu, &ea, sz);
        if (sz == SZ_W) v = (uint32_t)(int32_t)(int16_t)(v & 0xFFFFu);
        (void)m68k_sub(cpu, cpu->a[rx], v, SZ_L, 0, 0);
        cpu->cycles += 6u;
        return;
    }

    // CMPM (opm in 4..6 and mode == 1)
    if (opm >= 4u && mode == 1u) {
        uint32_t sz = decode_size2(opm & 3u);
        M68K_EA sy = m68k_resolve_ea(cpu, 3u, ry, sz);
        M68K_EA sx = m68k_resolve_ea(cpu, 3u, rx, sz);
        uint32_t vy = m68k_ea_read(cpu, &sy, sz);
        uint32_t vx = m68k_ea_read(cpu, &sx, sz);
        (void)m68k_sub(cpu, vx, vy, sz, 0, 0);
        cpu->cycles += 12u;
        return;
    }

    uint32_t sz = decode_size2(opm & 3u);
    M68K_EA ea = m68k_resolve_ea(cpu, mode, ry, sz);
    uint32_t v = m68k_ea_read(cpu, &ea, sz);
    if (opm < 3u) { // CMP
        (void)m68k_sub(cpu, cpu->d[rx], v, sz, 0, 0);
    } else { // EOR
        uint32_t res = v ^ cpu->d[rx];
        m68k_ea_write(cpu, &ea, sz, res);
        m68k_set_nz(cpu, res, sz);
    }
    cpu->cycles += 4u;
}

static void exec_groupC(M68K *cpu, uint16_t op) {
    uint32_t rx   = (op >> 9) & 7u;
    uint32_t opm  = (op >> 6) & 7u;
    uint32_t mode = (op >> 3) & 7u;
    uint32_t ry   = op & 7u;

    // ABCD: 1100 xxx 10000 m yyy
    if ((op & 0x01F0u) == 0x0100u) {
        if (op & 8u) {
            cpu->a[ry] = (cpu->a[ry] - ((ry == 7u) ? 2u : 1u)) & 0x00FFFFFFu;
            cpu->a[rx] = (cpu->a[rx] - ((rx == 7u) ? 2u : 1u)) & 0x00FFFFFFu;
            uint8_t s = m68k_read8(cpu, cpu->a[ry]);
            uint8_t d = m68k_read8(cpu, cpu->a[rx]);
            m68k_write8(cpu, cpu->a[rx], m68k_abcd(cpu, d, s));
            cpu->cycles += 18u;
        } else {
            uint8_t res = m68k_abcd(cpu, (uint8_t)cpu->d[rx], (uint8_t)cpu->d[ry]);
            cpu->d[rx] = (cpu->d[rx] & 0xFFFFFF00u) | res;
            cpu->cycles += 6u;
        }
        return;
    }

    // EXG: 1100 xxx 1 ooooo yyy
    if ((op & 0x0130u) == 0x0100u && (opm == 5u || opm == 6u)) {
        uint32_t exg_mode = (op >> 3) & 0x1Fu;
        if (exg_mode == 0x08u) { // Dx <-> Dy
            uint32_t t = cpu->d[rx]; cpu->d[rx] = cpu->d[ry]; cpu->d[ry] = t;
            cpu->cycles += 6u; return;
        } else if (exg_mode == 0x09u) { // Ax <-> Ay
            uint32_t t = cpu->a[rx]; cpu->a[rx] = cpu->a[ry]; cpu->a[ry] = t;
            cpu->cycles += 6u; return;
        } else if (exg_mode == 0x11u) { // Dx <-> Ay
            uint32_t t = cpu->d[rx]; cpu->d[rx] = cpu->a[ry]; cpu->a[ry] = t;
            cpu->cycles += 6u; return;
        }
    }

    // MULU (opm==3) / MULS (opm==7)
    if (opm == 3u || opm == 7u) {
        M68K_EA ea = m68k_resolve_ea(cpu, mode, ry, SZ_W);
        uint16_t src = (uint16_t)m68k_ea_read(cpu, &ea, SZ_W);
        uint32_t res;
        if (opm == 3u) {
            res = (uint32_t)(cpu->d[rx] & 0xFFFFu) * (uint32_t)src;
        } else {
            res = (uint32_t)((int32_t)(int16_t)(cpu->d[rx] & 0xFFFFu) * (int32_t)(int16_t)src);
        }
        cpu->d[rx] = res;
        m68k_set_nz(cpu, res, SZ_L);
        cpu->cycles += 70u;
        return;
    }

    // AND
    uint32_t sz = decode_size2(opm & 3u);
    M68K_EA ea = m68k_resolve_ea(cpu, mode, ry, sz);
    uint32_t v = m68k_ea_read(cpu, &ea, sz);
    if (opm < 3u) {
        uint32_t res = cpu->d[rx] & v;
        M68K_EA dst = {0, (uint8_t)rx, 0};
        m68k_ea_write(cpu, &dst, sz, res);
        m68k_set_nz(cpu, res, sz);
    } else {
        uint32_t res = v & cpu->d[rx];
        m68k_ea_write(cpu, &ea, sz, res);
        m68k_set_nz(cpu, res, sz);
    }
    cpu->cycles += 6u;
}

static void exec_groupE(M68K *cpu, uint16_t op) {
    uint32_t sz_bits = (op >> 6) & 3u;
    uint32_t dir = (op >> 8) & 1u;

    if (sz_bits == 3u) {
        // Memory shift/rotate by 1 bit (word size)
        uint32_t type = (op >> 9) & 3u;
        uint32_t mode = (op >> 3) & 7u;
        uint32_t reg  = op & 7u;
        M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, SZ_W);
        uint32_t v = m68k_ea_read(cpu, &ea, SZ_W);
        uint32_t res = m68k_shift(cpu, v, SZ_W, type, dir, 1u);
        m68k_ea_write(cpu, &ea, SZ_W, res);
        cpu->cycles += 8u;
    } else {
        uint32_t sz = decode_size2(sz_bits);
        uint32_t cnt_reg = (op >> 9) & 7u;
        uint32_t ir = (op >> 5) & 1u;
        uint32_t type = (op >> 3) & 3u;
        uint32_t dreg = op & 7u;
        uint32_t cnt = ir ? (cpu->d[cnt_reg] & 63u) : (cnt_reg == 0u ? 8u : cnt_reg);
        uint32_t res = m68k_shift(cpu, cpu->d[dreg], sz, type, dir, cnt);
        M68K_EA dst = {0, (uint8_t)dreg, 0};
        m68k_ea_write(cpu, &dst, sz, res);
        cpu->cycles += 6u + 2u * cnt;
    }
}

void m68k_step(M68K *cpu) {
    if (cpu->halted) return;

    uint16_t op = m68k_fetch16(cpu);
    cpu->insn_count++;

    switch (op >> 12) {
    case 0x0: exec_group0(cpu, op); break;
    case 0x1: exec_move(cpu, op, SZ_B); break;
    case 0x2: exec_move(cpu, op, SZ_L); break;
    case 0x3: exec_move(cpu, op, SZ_W); break;
    case 0x4: exec_group4(cpu, op); break;
    case 0x5: exec_group5(cpu, op); break;
    case 0x6: exec_group6(cpu, op); break;
    case 0x7: { // MOVEQ #imm8, Dn
        uint32_t rx = (op >> 9) & 7u;
        int32_t v = (int32_t)(int8_t)(op & 0xFFu);
        cpu->d[rx] = (uint32_t)v;
        m68k_set_nz(cpu, (uint32_t)v, SZ_L);
        cpu->cycles += 4u;
        break;
    }
    case 0x8: exec_group8(cpu, op); break;
    case 0x9: exec_group9_D(cpu, op, 0); break;
    case 0xA: // Line-A (1010) Unimplemented Instruction Trap (Mac Toolbox style!)
        cpu->line_a_traps++;
        cpu->pc = (cpu->pc - 2u) & 0x00FFFFFFu; // point stacked PC at 0xAxxx word!
        m68k_exception(cpu, VEC_LINE_A);
        break;
    case 0xB: exec_groupB(cpu, op); break;
    case 0xC: exec_groupC(cpu, op); break;
    case 0xD: exec_group9_D(cpu, op, 1); break;
    case 0xE: exec_groupE(cpu, op); break;
    case 0xF: // Line-F (1111) Unimplemented Instruction Trap (Coprocessor / FPU style!)
        cpu->line_f_traps++;
        cpu->pc = (cpu->pc - 2u) & 0x00FFFFFFu; // point stacked PC at 0xFxxx word!
        m68k_exception(cpu, VEC_LINE_F);
        break;
    }
}
