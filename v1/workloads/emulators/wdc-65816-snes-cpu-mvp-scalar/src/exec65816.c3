module exec65816;

import cpu65816;
import addr_modes;

fn void clr_p(cpu65816::Cpu65816* cpu, uint mask) @inline {
    cpu.p = (char)((uint)cpu.p & (~mask & 0xFF));
}

fn void set_p(cpu65816::Cpu65816* cpu, uint mask) @inline {
    cpu.p = (char)((uint)cpu.p | (mask & 0xFF));
}

fn void set_nz8(cpu65816::Cpu65816* cpu, char v) @inline {
    clr_p(cpu, (uint)cpu65816::FLAG_N | (uint)cpu65816::FLAG_Z);
    if (v == 0) set_p(cpu, (uint)cpu65816::FLAG_Z);
    if ((v & 0x80) != 0) set_p(cpu, (uint)cpu65816::FLAG_N);
}

fn void set_nz16(cpu65816::Cpu65816* cpu, ushort v) @inline {
    clr_p(cpu, (uint)cpu65816::FLAG_N | (uint)cpu65816::FLAG_Z);
    if (v == 0) set_p(cpu, (uint)cpu65816::FLAG_Z);
    if ((v & 0x8000) != 0) set_p(cpu, (uint)cpu65816::FLAG_N);
}

fn ushort read_m(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus, addr_modes::EffAddr ea) @inline {
    if (cpu65816::is_m8(cpu)) {
        return (ushort)cpu65816::bus_read8(bus, ea.bank, ea.addr);
    }
    return cpu65816::bus_read16(bus, ea.bank, ea.addr);
}

fn void write_m(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus, addr_modes::EffAddr ea, ushort val) @inline {
    if (cpu65816::is_m8(cpu)) {
        cpu65816::bus_write8(bus, ea.bank, ea.addr, (char)(val & 0xFF));
    } else {
        cpu65816::bus_write16(bus, ea.bank, ea.addr, val);
    }
}

fn ushort read_imm_m(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    if (cpu65816::is_m8(cpu)) return (ushort)addr_modes::fetch8(cpu, bus);
    return addr_modes::fetch16(cpu, bus);
}

fn ushort read_imm_x(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    if (cpu65816::is_x8(cpu)) return (ushort)addr_modes::fetch8(cpu, bus);
    return addr_modes::fetch16(cpu, bus);
}

fn void op_lda(cpu65816::Cpu65816* cpu, ushort val) @inline {
    if (cpu65816::is_m8(cpu)) {
        cpu.a = (cpu.a & 0xFF00) | (val & 0x00FF);
        set_nz8(cpu, (char)(val & 0xFF));
    } else {
        cpu.a = val;
        set_nz16(cpu, val);
    }
}

fn void op_ldx(cpu65816::Cpu65816* cpu, ushort val) @inline {
    if (cpu65816::is_x8(cpu)) {
        cpu.x = val & 0x00FF;
        set_nz8(cpu, (char)(val & 0xFF));
    } else {
        cpu.x = val;
        set_nz16(cpu, val);
    }
}

fn void op_ldy(cpu65816::Cpu65816* cpu, ushort val) @inline {
    if (cpu65816::is_x8(cpu)) {
        cpu.y = val & 0x00FF;
        set_nz8(cpu, (char)(val & 0xFF));
    } else {
        cpu.y = val;
        set_nz16(cpu, val);
    }
}

fn void op_adc(cpu65816::Cpu65816* cpu, ushort val) {
    uint carry = (cpu.p & cpu65816::FLAG_C) != 0 ? 1 : 0;
    bool dec = (cpu.p & cpu65816::FLAG_D) != 0;

    if (cpu65816::is_m8(cpu)) {
        uint a = (uint)(cpu.a & 0xFF);
        uint b = (uint)(val & 0xFF);
        uint res;
        if (!dec) {
            res = a + b + carry;
            clr_p(cpu, (uint)cpu65816::FLAG_C | (uint)cpu65816::FLAG_V);
            if (((~(a ^ b)) & (a ^ res) & 0x80) != 0) set_p(cpu, (uint)cpu65816::FLAG_V);
            if (res > 0xFF) set_p(cpu, (uint)cpu65816::FLAG_C);
        } else {
            cpu.bcd_ops++;
            uint lo = (a & 0x0F) + (b & 0x0F) + carry;
            if (lo > 9) lo += 6;
            uint hi = (a >> 4) + (b >> 4) + (lo > 15 ? 1 : 0);
            uint bin = (a & 0xF0) + (b & 0xF0) + (lo & 0x0F) + (lo > 15 ? 0x10 : 0);
            clr_p(cpu, (uint)cpu65816::FLAG_C | (uint)cpu65816::FLAG_V);
            if (((~(a ^ b)) & (a ^ bin) & 0x80) != 0) set_p(cpu, (uint)cpu65816::FLAG_V);
            if (hi > 9) hi += 6;
            if (hi > 15) set_p(cpu, (uint)cpu65816::FLAG_C);
            res = ((hi & 0x0F) << 4) | (lo & 0x0F);
        }
        cpu.a = (cpu.a & 0xFF00) | (ushort)(res & 0xFF);
        set_nz8(cpu, (char)(res & 0xFF));
    } else {
        uint a = (uint)cpu.a;
        uint b = (uint)val;
        uint res;
        if (!dec) {
            res = a + b + carry;
            clr_p(cpu, (uint)cpu65816::FLAG_C | (uint)cpu65816::FLAG_V);
            if (((~(a ^ b)) & (a ^ res) & 0x8000) != 0) set_p(cpu, (uint)cpu65816::FLAG_V);
            if (res > 0xFFFF) set_p(cpu, (uint)cpu65816::FLAG_C);
        } else {
            cpu.bcd_ops++;
            uint c = carry;
            uint out_v = 0;
            for (uint nib = 0; nib < 4; nib++) {
                uint d = ((a >> (nib * 4)) & 0xF) + ((b >> (nib * 4)) & 0xF) + c;
                if (d > 9) { d += 6; c = 1; } else { c = 0; }
                out_v |= (d & 0xF) << (nib * 4);
            }
            clr_p(cpu, (uint)cpu65816::FLAG_C | (uint)cpu65816::FLAG_V);
            if (c != 0) set_p(cpu, (uint)cpu65816::FLAG_C);
            if (((~(a ^ b)) & (a ^ out_v) & 0x8000) != 0) set_p(cpu, (uint)cpu65816::FLAG_V);
            res = out_v;
        }
        cpu.a = (ushort)(res & 0xFFFF);
        set_nz16(cpu, cpu.a);
    }
}

fn void op_sbc(cpu65816::Cpu65816* cpu, ushort val) {
    uint carry = (cpu.p & cpu65816::FLAG_C) != 0 ? 1 : 0;
    bool dec = (cpu.p & cpu65816::FLAG_D) != 0;

    if (cpu65816::is_m8(cpu)) {
        uint a = (uint)(cpu.a & 0xFF);
        uint b = (uint)(val & 0xFF) ^ 0xFF;
        if (!dec) {
            uint res = a + b + carry;
            clr_p(cpu, (uint)cpu65816::FLAG_C | (uint)cpu65816::FLAG_V);
            if (((~(a ^ b)) & (a ^ res) & 0x80) != 0) set_p(cpu, (uint)cpu65816::FLAG_V);
            if (res > 0xFF) set_p(cpu, (uint)cpu65816::FLAG_C);
            cpu.a = (cpu.a & 0xFF00) | (ushort)(res & 0xFF);
            set_nz8(cpu, (char)(res & 0xFF));
        } else {
            cpu.bcd_ops++;
            uint borrow = 1 - carry;
            uint raw_b = (uint)(val & 0xFF);
            int lo = (int)(a & 0x0F) - (int)(raw_b & 0x0F) - (int)borrow;
            if (lo < 0) lo -= 6;
            int hi = (int)(a >> 4) - (int)(raw_b >> 4) - (lo < 0 ? 1 : 0);
            clr_p(cpu, (uint)cpu65816::FLAG_C | (uint)cpu65816::FLAG_V);
            if (hi >= 0) set_p(cpu, (uint)cpu65816::FLAG_C);
            if (hi < 0) hi -= 6;
            uint res = (uint)(((hi & 0x0F) << 4) | (lo & 0x0F));
            cpu.a = (cpu.a & 0xFF00) | (ushort)(res & 0xFF);
            set_nz8(cpu, (char)(res & 0xFF));
        }
    } else {
        uint a = (uint)cpu.a;
        uint b = (uint)val ^ 0xFFFF;
        if (!dec) {
            uint res = a + b + carry;
            clr_p(cpu, (uint)cpu65816::FLAG_C | (uint)cpu65816::FLAG_V);
            if (((~(a ^ b)) & (a ^ res) & 0x8000) != 0) set_p(cpu, (uint)cpu65816::FLAG_V);
            if (res > 0xFFFF) set_p(cpu, (uint)cpu65816::FLAG_C);
            cpu.a = (ushort)(res & 0xFFFF);
            set_nz16(cpu, cpu.a);
        } else {
            cpu.bcd_ops++;
            uint borrow = 1 - carry;
            uint out_v = 0;
            for (uint nib = 0; nib < 4; nib++) {
                int d = (int)((a >> (nib * 4)) & 0xF) - (int)((val >> (nib * 4)) & 0xF) - (int)borrow;
                if (d < 0) { d += 10; borrow = 1; } else { borrow = 0; }
                out_v |= (uint)(d & 0xF) << (nib * 4);
            }
            clr_p(cpu, (uint)cpu65816::FLAG_C | (uint)cpu65816::FLAG_V);
            if (borrow == 0) set_p(cpu, (uint)cpu65816::FLAG_C);
            cpu.a = (ushort)(out_v & 0xFFFF);
            set_nz16(cpu, cpu.a);
        }
    }
}

fn void op_cmp_w(cpu65816::Cpu65816* cpu, ushort reg, ushort val, bool w8) @inline {
    if (w8) {
        uint r = (uint)(reg & 0xFF);
        uint v = (uint)(val & 0xFF);
        clr_p(cpu, (uint)cpu65816::FLAG_C);
        if (r >= v) set_p(cpu, (uint)cpu65816::FLAG_C);
        set_nz8(cpu, (char)((r - v) & 0xFF));
    } else {
        uint r = (uint)reg;
        uint v = (uint)val;
        clr_p(cpu, (uint)cpu65816::FLAG_C);
        if (r >= v) set_p(cpu, (uint)cpu65816::FLAG_C);
        set_nz16(cpu, (ushort)((r - v) & 0xFFFF));
    }
}

fn void op_and(cpu65816::Cpu65816* cpu, ushort val) @inline {
    if (cpu65816::is_m8(cpu)) {
        char res = (char)((cpu.a & val) & 0xFF);
        cpu.a = (cpu.a & 0xFF00) | (ushort)res;
        set_nz8(cpu, res);
    } else {
        cpu.a &= val;
        set_nz16(cpu, cpu.a);
    }
}

fn void op_ora(cpu65816::Cpu65816* cpu, ushort val) @inline {
    if (cpu65816::is_m8(cpu)) {
        char res = (char)((cpu.a | val) & 0xFF);
        cpu.a = (cpu.a & 0xFF00) | (ushort)res;
        set_nz8(cpu, res);
    } else {
        cpu.a |= val;
        set_nz16(cpu, cpu.a);
    }
}

fn void op_eor(cpu65816::Cpu65816* cpu, ushort val) @inline {
    if (cpu65816::is_m8(cpu)) {
        char res = (char)((cpu.a ^ val) & 0xFF);
        cpu.a = (cpu.a & 0xFF00) | (ushort)res;
        set_nz8(cpu, res);
    } else {
        cpu.a ^= val;
        set_nz16(cpu, cpu.a);
    }
}

fn ushort op_asl_val(cpu65816::Cpu65816* cpu, ushort v) @inline {
    clr_p(cpu, (uint)cpu65816::FLAG_C);
    if (cpu65816::is_m8(cpu)) {
        if ((v & 0x80) != 0) set_p(cpu, (uint)cpu65816::FLAG_C);
        char r = (char)((v << 1) & 0xFF);
        set_nz8(cpu, r);
        return (ushort)r;
    }
    if ((v & 0x8000) != 0) set_p(cpu, (uint)cpu65816::FLAG_C);
    ushort r = (ushort)(v << 1);
    set_nz16(cpu, r);
    return r;
}

fn ushort op_lsr_val(cpu65816::Cpu65816* cpu, ushort v) @inline {
    clr_p(cpu, (uint)cpu65816::FLAG_C);
    if ((v & 1) != 0) set_p(cpu, (uint)cpu65816::FLAG_C);
    if (cpu65816::is_m8(cpu)) {
        char r = (char)((v & 0xFF) >> 1);
        set_nz8(cpu, r);
        return (ushort)r;
    }
    ushort r = v >> 1;
    set_nz16(cpu, r);
    return r;
}

fn ushort op_rol_val(cpu65816::Cpu65816* cpu, ushort v) @inline {
    ushort c = (cpu.p & cpu65816::FLAG_C) != 0 ? 1 : 0;
    clr_p(cpu, (uint)cpu65816::FLAG_C);
    if (cpu65816::is_m8(cpu)) {
        if ((v & 0x80) != 0) set_p(cpu, (uint)cpu65816::FLAG_C);
        char r = (char)(((v << 1) | c) & 0xFF);
        set_nz8(cpu, r);
        return (ushort)r;
    }
    if ((v & 0x8000) != 0) set_p(cpu, (uint)cpu65816::FLAG_C);
    ushort r = (ushort)((v << 1) | c);
    set_nz16(cpu, r);
    return r;
}

fn ushort op_ror_val(cpu65816::Cpu65816* cpu, ushort v) @inline {
    bool c = (cpu.p & cpu65816::FLAG_C) != 0;
    clr_p(cpu, (uint)cpu65816::FLAG_C);
    if ((v & 1) != 0) set_p(cpu, (uint)cpu65816::FLAG_C);
    if (cpu65816::is_m8(cpu)) {
        char r = (char)(((v & 0xFF) >> 1) | (c ? 0x80 : 0));
        set_nz8(cpu, r);
        return (ushort)r;
    }
    ushort r = (ushort)((v >> 1) | (c ? 0x8000 : 0));
    set_nz16(cpu, r);
    return r;
}

fn void branch8(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus, bool cond) @inline {
    ichar rel = (ichar)addr_modes::fetch8(cpu, bus);
    if (cond) {
        cpu.pc = (ushort)((int)cpu.pc + (int)rel);
        cpu.cycles++;
    }
}

fn void step65816(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) {
    if (cpu.stopped) return;
    char op = addr_modes::fetch8(cpu, bus);
    cpu.insns++;
    cpu.cycles += 2;

    switch (op) {
        // --- Status / Mode control ---
        case 0x18: clr_p(cpu, (uint)cpu65816::FLAG_C); break; // CLC
        case 0x38: set_p(cpu, (uint)cpu65816::FLAG_C); break; // SEC
        case 0x58: clr_p(cpu, (uint)cpu65816::FLAG_I); break; // CLI
        case 0x78: set_p(cpu, (uint)cpu65816::FLAG_I); break; // SEI
        case 0xB8: clr_p(cpu, (uint)cpu65816::FLAG_V); break; // CLV
        case 0xD8: clr_p(cpu, (uint)cpu65816::FLAG_D); break; // CLD
        case 0xF8: set_p(cpu, (uint)cpu65816::FLAG_D); break; // SED
        case 0xC2: { // REP #imm
            char imm = addr_modes::fetch8(cpu, bus);
            clr_p(cpu, (uint)imm);
            cpu65816::enforce_modes(cpu);
            cpu.mode_switches++;
            break;
        }
        case 0xE2: { // SEP #imm
            char imm = addr_modes::fetch8(cpu, bus);
            set_p(cpu, (uint)imm);
            cpu65816::enforce_modes(cpu);
            cpu.mode_switches++;
            break;
        }
        case 0xFB: { // XCE
            bool old_e = cpu.e;
            cpu.e = (cpu.p & cpu65816::FLAG_C) != 0;
            if (old_e) { set_p(cpu, (uint)cpu65816::FLAG_C); }
            else { clr_p(cpu, (uint)cpu65816::FLAG_C); }
            cpu65816::enforce_modes(cpu);
            cpu.mode_switches++;
            break;
        }
        case 0xEB: { // XBA
            char lo = (char)(cpu.a & 0xFF);
            char hi = (char)((cpu.a >> 8) & 0xFF);
            cpu.a = ((ushort)lo << 8) | (ushort)hi;
            set_nz8(cpu, hi);
            break;
        }
        case 0xEA: break; // NOP
        case 0xDB: cpu.stopped = true; break; // STP

        // --- Transfers ---
        case 0xAA: op_ldx(cpu, cpu.a); break;
        case 0x8A: op_lda(cpu, cpu.x); break;
        case 0xA8: op_ldy(cpu, cpu.a); break;
        case 0x98: op_lda(cpu, cpu.y); break;
        case 0xBA: op_ldx(cpu, cpu.sp); break;
        case 0x9A:
            cpu.sp = cpu.e ? (0x0100 | (cpu.x & 0xFF)) : cpu.x;
            break;
        case 0x9B: op_ldy(cpu, cpu.x); break;
        case 0xBB: op_ldx(cpu, cpu.y); break;
        case 0x5B: cpu.dp = cpu.a; set_nz16(cpu, cpu.dp); break;
        case 0x7B: cpu.a = cpu.dp; set_nz16(cpu, cpu.a); break;
        case 0x1B:
            cpu.sp = cpu.e ? (0x0100 | (cpu.a & 0xFF)) : cpu.a;
            break;
        case 0x3B: cpu.a = cpu.sp; set_nz16(cpu, cpu.a); break;

        // --- Stack push/pop ---
        case 0x48:
            if (cpu65816::is_m8(cpu)) { addr_modes::push8(cpu, bus, (char)(cpu.a & 0xFF)); }
            else { addr_modes::push16(cpu, bus, cpu.a); }
            break;
        case 0x68:
            if (cpu65816::is_m8(cpu)) { op_lda(cpu, (ushort)addr_modes::pop8(cpu, bus)); }
            else { op_lda(cpu, addr_modes::pop16(cpu, bus)); }
            break;
        case 0xDA:
            if (cpu65816::is_x8(cpu)) { addr_modes::push8(cpu, bus, (char)(cpu.x & 0xFF)); }
            else { addr_modes::push16(cpu, bus, cpu.x); }
            break;
        case 0xFA:
            if (cpu65816::is_x8(cpu)) { op_ldx(cpu, (ushort)addr_modes::pop8(cpu, bus)); }
            else { op_ldx(cpu, addr_modes::pop16(cpu, bus)); }
            break;
        case 0x5A:
            if (cpu65816::is_x8(cpu)) { addr_modes::push8(cpu, bus, (char)(cpu.y & 0xFF)); }
            else { addr_modes::push16(cpu, bus, cpu.y); }
            break;
        case 0x7A:
            if (cpu65816::is_x8(cpu)) { op_ldy(cpu, (ushort)addr_modes::pop8(cpu, bus)); }
            else { op_ldy(cpu, addr_modes::pop16(cpu, bus)); }
            break;
        case 0x08: addr_modes::push8(cpu, bus, cpu.p); break;
        case 0x28: cpu.p = addr_modes::pop8(cpu, bus); cpu65816::enforce_modes(cpu); break;
        case 0x8B: addr_modes::push8(cpu, bus, cpu.dbr); break;
        case 0xAB: cpu.dbr = addr_modes::pop8(cpu, bus); set_nz8(cpu, cpu.dbr); break;
        case 0x4B: addr_modes::push8(cpu, bus, cpu.pbr); break;
        case 0x0B: addr_modes::push16(cpu, bus, cpu.dp); break;
        case 0x2B: cpu.dp = addr_modes::pop16(cpu, bus); set_nz16(cpu, cpu.dp); break;
        case 0xF4: addr_modes::push16(cpu, bus, addr_modes::fetch16(cpu, bus)); break;
        case 0xD4: {
            addr_modes::EffAddr ea = addr_modes::mode_dp(cpu, bus);
            addr_modes::push16(cpu, bus, cpu65816::bus_read16(bus, 0, ea.addr));
            break;
        }
        case 0x62: {
            short rel = (short)addr_modes::fetch16(cpu, bus);
            addr_modes::push16(cpu, bus, (ushort)((int)cpu.pc + (int)rel));
            break;
        }

        // --- Inc / Dec X, Y, A ---
        case 0x1A:
            if (cpu65816::is_m8(cpu)) {
                char r = (char)((cpu.a + 1) & 0xFF);
                cpu.a = (cpu.a & 0xFF00) | (ushort)r;
                set_nz8(cpu, r);
            } else {
                cpu.a++;
                set_nz16(cpu, cpu.a);
            }
            break;
        case 0x3A:
            if (cpu65816::is_m8(cpu)) {
                char r = (char)((cpu.a - 1) & 0xFF);
                cpu.a = (cpu.a & 0xFF00) | (ushort)r;
                set_nz8(cpu, r);
            } else {
                cpu.a--;
                set_nz16(cpu, cpu.a);
            }
            break;
        case 0xE8: op_ldx(cpu, (ushort)(cpu.x + 1)); break;
        case 0xCA: op_ldx(cpu, (ushort)(cpu.x - 1)); break;
        case 0xC8: op_ldy(cpu, (ushort)(cpu.y + 1)); break;
        case 0x88: op_ldy(cpu, (ushort)(cpu.y - 1)); break;

        // --- Shifts on A ---
        case 0x0A: {
            ushort r = op_asl_val(cpu, cpu.a);
            cpu.a = cpu65816::is_m8(cpu) ? ((cpu.a & 0xFF00) | (r & 0xFF)) : r;
            break;
        }
        case 0x4A: {
            ushort r = op_lsr_val(cpu, cpu.a);
            cpu.a = cpu65816::is_m8(cpu) ? ((cpu.a & 0xFF00) | (r & 0xFF)) : r;
            break;
        }
        case 0x2A: {
            ushort r = op_rol_val(cpu, cpu.a);
            cpu.a = cpu65816::is_m8(cpu) ? ((cpu.a & 0xFF00) | (r & 0xFF)) : r;
            break;
        }
        case 0x6A: {
            ushort r = op_ror_val(cpu, cpu.a);
            cpu.a = cpu65816::is_m8(cpu) ? ((cpu.a & 0xFF00) | (r & 0xFF)) : r;
            break;
        }

        // --- Branches ---
        case 0x10: branch8(cpu, bus, (cpu.p & cpu65816::FLAG_N) == 0); break;
        case 0x30: branch8(cpu, bus, (cpu.p & cpu65816::FLAG_N) != 0); break;
        case 0x50: branch8(cpu, bus, (cpu.p & cpu65816::FLAG_V) == 0); break;
        case 0x70: branch8(cpu, bus, (cpu.p & cpu65816::FLAG_V) != 0); break;
        case 0x80: branch8(cpu, bus, true); break;
        case 0x90: branch8(cpu, bus, (cpu.p & cpu65816::FLAG_C) == 0); break;
        case 0xB0: branch8(cpu, bus, (cpu.p & cpu65816::FLAG_C) != 0); break;
        case 0xD0: branch8(cpu, bus, (cpu.p & cpu65816::FLAG_Z) == 0); break;
        case 0xF0: branch8(cpu, bus, (cpu.p & cpu65816::FLAG_Z) != 0); break;
        case 0x82: {
            short rel = (short)addr_modes::fetch16(cpu, bus);
            cpu.pc = (ushort)((int)cpu.pc + (int)rel);
            break;
        }

        // --- Jumps & Calls ---
        case 0x4C: cpu.pc = addr_modes::fetch16(cpu, bus); break;
        case 0x5C: {
            uint v = addr_modes::fetch24(cpu, bus);
            cpu.pbr = (char)((v >> 16) & 0xFF);
            cpu.pc = (ushort)(v & 0xFFFF);
            break;
        }
        case 0x20: {
            ushort target = addr_modes::fetch16(cpu, bus);
            addr_modes::push16(cpu, bus, (ushort)(cpu.pc - 1));
            cpu.pc = target;
            break;
        }
        case 0x22: {
            uint v = addr_modes::fetch24(cpu, bus);
            addr_modes::push8(cpu, bus, cpu.pbr);
            addr_modes::push16(cpu, bus, (ushort)(cpu.pc - 1));
            cpu.pbr = (char)((v >> 16) & 0xFF);
            cpu.pc = (ushort)(v & 0xFFFF);
            break;
        }
        case 0x60:
            cpu.pc = (ushort)(addr_modes::pop16(cpu, bus) + 1);
            break;
        case 0x6B:
            cpu.pc = (ushort)(addr_modes::pop16(cpu, bus) + 1);
            cpu.pbr = addr_modes::pop8(cpu, bus);
            break;
        case 0x00:
        case 0x02: {
            addr_modes::fetch8(cpu, bus);
            cpu.interrupts++;
            if (!cpu.e) addr_modes::push8(cpu, bus, cpu.pbr);
            addr_modes::push16(cpu, bus, cpu.pc);
            addr_modes::push8(cpu, bus, cpu.p);
            set_p(cpu, (uint)cpu65816::FLAG_I);
            clr_p(cpu, (uint)cpu65816::FLAG_D);
            cpu.pbr = 0;
            ushort vec = (op == 0x00) ? (cpu.e ? 0xFFFE : 0xFFE6) : (cpu.e ? 0xFFF4 : 0xFFE4);
            cpu.pc = cpu65816::bus_read16(bus, 0, vec);
            break;
        }
        case 0x40:
            cpu.p = addr_modes::pop8(cpu, bus);
            cpu.pc = addr_modes::pop16(cpu, bus);
            if (!cpu.e) cpu.pbr = addr_modes::pop8(cpu, bus);
            cpu65816::enforce_modes(cpu);
            break;

        // --- Block Moves MVN (0x54) & MVP (0x44) ---
        case 0x54:
        case 0x44: {
            char dst_bank = addr_modes::fetch8(cpu, bus);
            char src_bank = addr_modes::fetch8(cpu, bus);
            cpu.dbr = dst_bank;
            ushort x_mask = cpu65816::is_x8(cpu) ? 0x00FF : 0xFFFF;
            uint count = (uint)cpu.a + 1;
            int dir = (op == 0x54) ? 1 : -1;
            for (uint i = 0; i < count; i++) {
                char b = cpu65816::bus_read8(bus, src_bank, cpu.x);
                cpu65816::bus_write8(bus, dst_bank, cpu.y, b);
                cpu.x = (ushort)(((int)cpu.x + dir) & (int)x_mask);
                cpu.y = (ushort)(((int)cpu.y + dir) & (int)x_mask);
                cpu.cycles += 7;
            }
            cpu.a = 0xFFFF;
            cpu.block_moves += count;
            break;
        }

        // --- LDA family ---
        case 0xA9: op_lda(cpu, read_imm_m(cpu, bus)); break;
        case 0xA5: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_dp(cpu, bus))); break;
        case 0xB5: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_dp_x(cpu, bus))); break;
        case 0xB2: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_dp_ind(cpu, bus))); break;
        case 0xA1: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_dp_x_ind(cpu, bus))); break;
        case 0xB1: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_dp_ind_y(cpu, bus))); break;
        case 0xA7: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_dp_ind_long(cpu, bus))); break;
        case 0xB7: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_dp_ind_long_y(cpu, bus))); break;
        case 0xA3: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_sr(cpu, bus))); break;
        case 0xB3: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_sr_ind_y(cpu, bus))); break;
        case 0xAD: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_abs(cpu, bus))); break;
        case 0xBD: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_abs_x(cpu, bus))); break;
        case 0xB9: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_abs_y(cpu, bus))); break;
        case 0xAF: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_long(cpu, bus))); break;
        case 0xBF: op_lda(cpu, read_m(cpu, bus, addr_modes::mode_long_x(cpu, bus))); break;

        // --- STA family ---
        case 0x85: write_m(cpu, bus, addr_modes::mode_dp(cpu, bus), cpu.a); break;
        case 0x95: write_m(cpu, bus, addr_modes::mode_dp_x(cpu, bus), cpu.a); break;
        case 0x92: write_m(cpu, bus, addr_modes::mode_dp_ind(cpu, bus), cpu.a); break;
        case 0x81: write_m(cpu, bus, addr_modes::mode_dp_x_ind(cpu, bus), cpu.a); break;
        case 0x91: write_m(cpu, bus, addr_modes::mode_dp_ind_y(cpu, bus), cpu.a); break;
        case 0x87: write_m(cpu, bus, addr_modes::mode_dp_ind_long(cpu, bus), cpu.a); break;
        case 0x97: write_m(cpu, bus, addr_modes::mode_dp_ind_long_y(cpu, bus), cpu.a); break;
        case 0x83: write_m(cpu, bus, addr_modes::mode_sr(cpu, bus), cpu.a); break;
        case 0x93: write_m(cpu, bus, addr_modes::mode_sr_ind_y(cpu, bus), cpu.a); break;
        case 0x8D: write_m(cpu, bus, addr_modes::mode_abs(cpu, bus), cpu.a); break;
        case 0x9D: write_m(cpu, bus, addr_modes::mode_abs_x(cpu, bus), cpu.a); break;
        case 0x99: write_m(cpu, bus, addr_modes::mode_abs_y(cpu, bus), cpu.a); break;
        case 0x8F: write_m(cpu, bus, addr_modes::mode_long(cpu, bus), cpu.a); break;
        case 0x9F: write_m(cpu, bus, addr_modes::mode_long_x(cpu, bus), cpu.a); break;

        // --- STZ family ---
        case 0x64: write_m(cpu, bus, addr_modes::mode_dp(cpu, bus), 0); break;
        case 0x74: write_m(cpu, bus, addr_modes::mode_dp_x(cpu, bus), 0); break;
        case 0x9C: write_m(cpu, bus, addr_modes::mode_abs(cpu, bus), 0); break;
        case 0x9E: write_m(cpu, bus, addr_modes::mode_abs_x(cpu, bus), 0); break;

        // --- LDX / LDY / STX / STY ---
        case 0xA2: op_ldx(cpu, read_imm_x(cpu, bus)); break;
        case 0xA6: op_ldx(cpu, cpu65816::is_x8(cpu) ? (ushort)cpu65816::bus_read8(bus, 0, addr_modes::mode_dp(cpu, bus).addr) : cpu65816::bus_read16(bus, 0, addr_modes::mode_dp(cpu, bus).addr)); break;
        case 0xAE: { addr_modes::EffAddr ea = addr_modes::mode_abs(cpu, bus); op_ldx(cpu, cpu65816::is_x8(cpu) ? (ushort)cpu65816::bus_read8(bus, ea.bank, ea.addr) : cpu65816::bus_read16(bus, ea.bank, ea.addr)); break; }
        case 0xA0: op_ldy(cpu, read_imm_x(cpu, bus)); break;
        case 0xA4: op_ldy(cpu, cpu65816::is_x8(cpu) ? (ushort)cpu65816::bus_read8(bus, 0, addr_modes::mode_dp(cpu, bus).addr) : cpu65816::bus_read16(bus, 0, addr_modes::mode_dp(cpu, bus).addr)); break;
        case 0xAC: { addr_modes::EffAddr ea = addr_modes::mode_abs(cpu, bus); op_ldy(cpu, cpu65816::is_x8(cpu) ? (ushort)cpu65816::bus_read8(bus, ea.bank, ea.addr) : cpu65816::bus_read16(bus, ea.bank, ea.addr)); break; }
        case 0x86: { addr_modes::EffAddr ea = addr_modes::mode_dp(cpu, bus); if (cpu65816::is_x8(cpu)) { cpu65816::bus_write8(bus, 0, ea.addr, (char)cpu.x); } else { cpu65816::bus_write16(bus, 0, ea.addr, cpu.x); } break; }
        case 0x8E: { addr_modes::EffAddr ea = addr_modes::mode_abs(cpu, bus); if (cpu65816::is_x8(cpu)) { cpu65816::bus_write8(bus, ea.bank, ea.addr, (char)cpu.x); } else { cpu65816::bus_write16(bus, ea.bank, ea.addr, cpu.x); } break; }
        case 0x84: { addr_modes::EffAddr ea = addr_modes::mode_dp(cpu, bus); if (cpu65816::is_x8(cpu)) { cpu65816::bus_write8(bus, 0, ea.addr, (char)cpu.y); } else { cpu65816::bus_write16(bus, 0, ea.addr, cpu.y); } break; }
        case 0x8C: { addr_modes::EffAddr ea = addr_modes::mode_abs(cpu, bus); if (cpu65816::is_x8(cpu)) { cpu65816::bus_write8(bus, ea.bank, ea.addr, (char)cpu.y); } else { cpu65816::bus_write16(bus, ea.bank, ea.addr, cpu.y); } break; }

        // --- ADC / SBC ---
        case 0x69: op_adc(cpu, read_imm_m(cpu, bus)); break;
        case 0x65: op_adc(cpu, read_m(cpu, bus, addr_modes::mode_dp(cpu, bus))); break;
        case 0x75: op_adc(cpu, read_m(cpu, bus, addr_modes::mode_dp_x(cpu, bus))); break;
        case 0x6D: op_adc(cpu, read_m(cpu, bus, addr_modes::mode_abs(cpu, bus))); break;
        case 0x7D: op_adc(cpu, read_m(cpu, bus, addr_modes::mode_abs_x(cpu, bus))); break;
        case 0x6F: op_adc(cpu, read_m(cpu, bus, addr_modes::mode_long(cpu, bus))); break;
        case 0x7F: op_adc(cpu, read_m(cpu, bus, addr_modes::mode_long_x(cpu, bus))); break;
        case 0x77: op_adc(cpu, read_m(cpu, bus, addr_modes::mode_dp_ind_long_y(cpu, bus))); break;
        case 0x63: op_adc(cpu, read_m(cpu, bus, addr_modes::mode_sr(cpu, bus))); break;

        case 0xE9: op_sbc(cpu, read_imm_m(cpu, bus)); break;
        case 0xE5: op_sbc(cpu, read_m(cpu, bus, addr_modes::mode_dp(cpu, bus))); break;
        case 0xF5: op_sbc(cpu, read_m(cpu, bus, addr_modes::mode_dp_x(cpu, bus))); break;
        case 0xED: op_sbc(cpu, read_m(cpu, bus, addr_modes::mode_abs(cpu, bus))); break;
        case 0xFD: op_sbc(cpu, read_m(cpu, bus, addr_modes::mode_abs_x(cpu, bus))); break;
        case 0xEF: op_sbc(cpu, read_m(cpu, bus, addr_modes::mode_long(cpu, bus))); break;
        case 0xFF: op_sbc(cpu, read_m(cpu, bus, addr_modes::mode_long_x(cpu, bus))); break;

        // --- AND / ORA / EOR ---
        case 0x29: op_and(cpu, read_imm_m(cpu, bus)); break;
        case 0x25: op_and(cpu, read_m(cpu, bus, addr_modes::mode_dp(cpu, bus))); break;
        case 0x2D: op_and(cpu, read_m(cpu, bus, addr_modes::mode_abs(cpu, bus))); break;
        case 0x2F: op_and(cpu, read_m(cpu, bus, addr_modes::mode_long(cpu, bus))); break;

        case 0x09: op_ora(cpu, read_imm_m(cpu, bus)); break;
        case 0x05: op_ora(cpu, read_m(cpu, bus, addr_modes::mode_dp(cpu, bus))); break;
        case 0x0D: op_ora(cpu, read_m(cpu, bus, addr_modes::mode_abs(cpu, bus))); break;
        case 0x0F: op_ora(cpu, read_m(cpu, bus, addr_modes::mode_long(cpu, bus))); break;

        case 0x49: op_eor(cpu, read_imm_m(cpu, bus)); break;
        case 0x45: op_eor(cpu, read_m(cpu, bus, addr_modes::mode_dp(cpu, bus))); break;
        case 0x4D: op_eor(cpu, read_m(cpu, bus, addr_modes::mode_abs(cpu, bus))); break;
        case 0x4F: op_eor(cpu, read_m(cpu, bus, addr_modes::mode_long(cpu, bus))); break;
        case 0x5F: op_eor(cpu, read_m(cpu, bus, addr_modes::mode_long_x(cpu, bus))); break;
        case 0x43: op_eor(cpu, read_m(cpu, bus, addr_modes::mode_sr(cpu, bus))); break;

        // --- CMP / CPX / CPY ---
        case 0xC9: op_cmp_w(cpu, cpu.a, read_imm_m(cpu, bus), cpu65816::is_m8(cpu)); break;
        case 0xC5: op_cmp_w(cpu, cpu.a, read_m(cpu, bus, addr_modes::mode_dp(cpu, bus)), cpu65816::is_m8(cpu)); break;
        case 0xCD: op_cmp_w(cpu, cpu.a, read_m(cpu, bus, addr_modes::mode_abs(cpu, bus)), cpu65816::is_m8(cpu)); break;
        case 0xCF: op_cmp_w(cpu, cpu.a, read_m(cpu, bus, addr_modes::mode_long(cpu, bus)), cpu65816::is_m8(cpu)); break;
        case 0xE0: op_cmp_w(cpu, cpu.x, read_imm_x(cpu, bus), cpu65816::is_x8(cpu)); break;
        case 0xC0: op_cmp_w(cpu, cpu.y, read_imm_x(cpu, bus), cpu65816::is_x8(cpu)); break;

        // --- RMW Memory ---
        case 0xE6: { addr_modes::EffAddr ea = addr_modes::mode_dp(cpu, bus); ushort v = (ushort)(read_m(cpu, bus, ea) + 1); if (cpu65816::is_m8(cpu)) { set_nz8(cpu, (char)v); } else { set_nz16(cpu, v); } write_m(cpu, bus, ea, v); break; }
        case 0xEE: { addr_modes::EffAddr ea = addr_modes::mode_abs(cpu, bus); ushort v = (ushort)(read_m(cpu, bus, ea) + 1); if (cpu65816::is_m8(cpu)) { set_nz8(cpu, (char)v); } else { set_nz16(cpu, v); } write_m(cpu, bus, ea, v); break; }
        case 0xC6: { addr_modes::EffAddr ea = addr_modes::mode_dp(cpu, bus); ushort v = (ushort)(read_m(cpu, bus, ea) - 1); if (cpu65816::is_m8(cpu)) { set_nz8(cpu, (char)v); } else { set_nz16(cpu, v); } write_m(cpu, bus, ea, v); break; }
        case 0xCE: { addr_modes::EffAddr ea = addr_modes::mode_abs(cpu, bus); ushort v = (ushort)(read_m(cpu, bus, ea) - 1); if (cpu65816::is_m8(cpu)) { set_nz8(cpu, (char)v); } else { set_nz16(cpu, v); } write_m(cpu, bus, ea, v); break; }
        case 0x06: { addr_modes::EffAddr ea = addr_modes::mode_dp(cpu, bus); write_m(cpu, bus, ea, op_asl_val(cpu, read_m(cpu, bus, ea))); break; }
        case 0x46: { addr_modes::EffAddr ea = addr_modes::mode_dp(cpu, bus); write_m(cpu, bus, ea, op_lsr_val(cpu, read_m(cpu, bus, ea))); break; }
        case 0x26: { addr_modes::EffAddr ea = addr_modes::mode_dp(cpu, bus); write_m(cpu, bus, ea, op_rol_val(cpu, read_m(cpu, bus, ea))); break; }
        case 0x66: { addr_modes::EffAddr ea = addr_modes::mode_dp(cpu, bus); write_m(cpu, bus, ea, op_ror_val(cpu, read_m(cpu, bus, ea))); break; }

        default:
            cpu.stopped = true;
            break;
    }
}
