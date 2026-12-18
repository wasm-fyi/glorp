module opcodes;

import cpu;
import cb_opcodes;

private void alu_add(ref Lr35902 c, ubyte val, bool with_carry) nothrow @nogc {
    uint cy = (with_carry && (c.f & FLAG_C) != 0) ? 1 : 0;
    uint res = c.a + val + cy;
    ubyte nf = 0;
    if ((res & 0xFF) == 0) nf |= FLAG_Z;
    if (((c.a & 0x0F) + (val & 0x0F) + cy) > 0x0F) nf |= FLAG_H;
    if (res > 0xFF) nf |= FLAG_C;
    c.a = cast(ubyte)(res & 0xFF);
    c.f = nf;
}

private void alu_sub(ref Lr35902 c, ubyte val, bool with_carry) nothrow @nogc {
    uint cy = (with_carry && (c.f & FLAG_C) != 0) ? 1 : 0;
    int res = cast(int)c.a - cast(int)val - cast(int)cy;
    ubyte nf = FLAG_N;
    if ((res & 0xFF) == 0) nf |= FLAG_Z;
    if ((cast(int)(c.a & 0x0F) - cast(int)(val & 0x0F) - cast(int)cy) < 0) nf |= FLAG_H;
    if (res < 0) nf |= FLAG_C;
    c.a = cast(ubyte)(res & 0xFF);
    c.f = nf;
}

private void alu_cp(ref Lr35902 c, ubyte val) nothrow @nogc {
    int res = cast(int)c.a - cast(int)val;
    ubyte nf = FLAG_N;
    if ((res & 0xFF) == 0) nf |= FLAG_Z;
    if ((c.a & 0x0F) < (val & 0x0F)) nf |= FLAG_H;
    if (res < 0) nf |= FLAG_C;
    c.f = nf;
}

private void alu_and(ref Lr35902 c, ubyte val) nothrow @nogc {
    c.a &= val;
    c.f = cast(ubyte)(FLAG_H | (c.a == 0 ? FLAG_Z : 0));
}

private void alu_xor(ref Lr35902 c, ubyte val) nothrow @nogc {
    c.a ^= val;
    c.f = cast(ubyte)(c.a == 0 ? FLAG_Z : 0);
}

private void alu_or(ref Lr35902 c, ubyte val) nothrow @nogc {
    c.a |= val;
    c.f = cast(ubyte)(c.a == 0 ? FLAG_Z : 0);
}

private ubyte inc8(ref Lr35902 c, ubyte v) nothrow @nogc {
    ubyte r = cast(ubyte)(v + 1);
    ubyte nf = c.f & FLAG_C;
    if (r == 0) nf |= FLAG_Z;
    if ((v & 0x0F) == 0x0F) nf |= FLAG_H;
    c.f = nf;
    return r;
}

private ubyte dec8(ref Lr35902 c, ubyte v) nothrow @nogc {
    ubyte r = cast(ubyte)(v - 1);
    ubyte nf = (c.f & FLAG_C) | FLAG_N;
    if (r == 0) nf |= FLAG_Z;
    if ((v & 0x0F) == 0x00) nf |= FLAG_H;
    c.f = nf;
    return r;
}

private void add_hl(ref Lr35902 c, ushort val) nothrow @nogc {
    c.bus.tick_tcycles(4);
    uint cur = c.hl();
    uint sum = cur + val;
    ubyte nf = c.f & FLAG_Z;
    if (((cur & 0x0FFF) + (val & 0x0FFF)) > 0x0FFF) nf |= FLAG_H;
    if (sum > 0xFFFF) nf |= FLAG_C;
    c.f = nf;
    c.set_hl(cast(ushort)(sum & 0xFFFF));
}

private ushort add_sp_e8(ref Lr35902 c, byte e) nothrow @nogc {
    uint u = cast(uint)cast(ubyte)e;
    uint sp = c.sp;
    ubyte nf = 0;
    if (((sp & 0x0F) + (u & 0x0F)) > 0x0F) nf |= FLAG_H;
    if (((sp & 0xFF) + (u & 0xFF)) > 0xFF) nf |= FLAG_C;
    c.f = nf;
    return cast(ushort)(cast(int)sp + cast(int)e);
}

private void exec_daa(ref Lr35902 c) nothrow @nogc {
    uint a = c.a;
    if ((c.f & FLAG_N) == 0) {
        if ((c.f & FLAG_H) != 0 || (a & 0x0F) > 9) a += 0x06;
        if ((c.f & FLAG_C) != 0 || a > 0x9F) {
            a += 0x60;
            c.f |= FLAG_C;
        }
    } else {
        if ((c.f & FLAG_H) != 0) a = (a - 6) & 0xFF;
        if ((c.f & FLAG_C) != 0) a -= 0x60;
    }
    c.f &= ~cast(ubyte)(FLAG_H | FLAG_Z);
    a &= 0xFF;
    if (a == 0) c.f |= FLAG_Z;
    c.a = cast(ubyte)a;
}

private bool check_cond(const ref Lr35902 c, ubyte cc) nothrow @nogc {
    final switch (cc & 3) {
        case 0: return (c.f & FLAG_Z) == 0; // NZ
        case 1: return (c.f & FLAG_Z) != 0; // Z
        case 2: return (c.f & FLAG_C) == 0; // NC
        case 3: return (c.f & FLAG_C) != 0; // C
    }
}

private ushort get_r16(const ref Lr35902 c, ubyte idx) nothrow @nogc {
    final switch (idx & 3) {
        case 0: return c.bc();
        case 1: return c.de();
        case 2: return c.hl();
        case 3: return c.sp;
    }
}

private void set_r16(ref Lr35902 c, ubyte idx, ushort v) nothrow @nogc {
    final switch (idx & 3) {
        case 0: c.set_bc(v); break;
        case 1: c.set_de(v); break;
        case 2: c.set_hl(v); break;
        case 3: c.sp = v; break;
    }
}

void step_cpu(ref Lr35902 c) nothrow @nogc {
    if (c.exit_hit) return;

    // Handle pending interrupts
    if (c.handle_interrupts()) return;

    if (c.halted || c.stopped) {
        c.bus.tick_tcycles(4);
        return;
    }

    // EI delayed enable applies after the instruction following EI
    bool enable_ime_after = false;
    if (c.ime_delay > 0) {
        --c.ime_delay;
        if (c.ime_delay == 0) enable_ime_after = true;
    }

    ubyte op = c.fetch8();
    ++c.instr_count;

    // Block 1: LD r, r' (0x40..0x7F) + HALT (0x76)
    if (op >= 0x40 && op <= 0x7F) {
        if (op == 0x76) {
            // HALT + HALT bug check
            if (!c.ime && (c.bus.reg_ie & c.bus.reg_if & 0x1F) != 0) {
                c.halt_bug = true;
                ++c.halt_bug_triggers;
            } else {
                c.halted = true;
            }
        } else {
            ubyte dst = (op >> 3) & 7;
            ubyte src = op & 7;
            c.set_r8(dst, c.get_r8(src));
        }
        if (enable_ime_after) c.ime = true;
        return;
    }

    // Block 2: ALU A, r (0x80..0xBF)
    if (op >= 0x80 && op <= 0xBF) {
        ubyte v = c.get_r8(op & 7);
        final switch ((op >> 3) & 7) {
            case 0: alu_add(c, v, false); break;
            case 1: alu_add(c, v, true); break;
            case 2: alu_sub(c, v, false); break;
            case 3: alu_sub(c, v, true); break;
            case 4: alu_and(c, v); break;
            case 5: alu_xor(c, v); break;
            case 6: alu_or(c, v); break;
            case 7: alu_cp(c, v); break;
        }
        if (enable_ime_after) c.ime = true;
        return;
    }

    // Block 0 & Block 3
    switch (op) {
        case 0x00: break; // NOP
        case 0x10: { // STOP
            ubyte stop_arg = c.fetch8();
            c.bus.sys_div = 0;
            // Custom ROM termination sentinel if STOP operand is 0x42
            if (stop_arg == 0x42) {
                c.exit_hit = true;
            } else {
                c.stopped = true;
            }
            break;
        }

        // LD r16, d16
        case 0x01: case 0x11: case 0x21: case 0x31:
            set_r16(c, (op >> 4) & 3, c.fetch16());
            break;

        // LD (BC/DE/HL+/HL-), A
        case 0x02: c.bus.write8(c.bc(), c.a); break;
        case 0x12: c.bus.write8(c.de(), c.a); break;
        case 0x22: { ushort p = c.hl(); c.bus.write8(p, c.a); c.set_hl(cast(ushort)(p + 1)); break; }
        case 0x32: { ushort p = c.hl(); c.bus.write8(p, c.a); c.set_hl(cast(ushort)(p - 1)); break; }

        // LD A, (BC/DE/HL+/HL-)
        case 0x0A: c.a = c.bus.read8(c.bc()); break;
        case 0x1A: c.a = c.bus.read8(c.de()); break;
        case 0x2A: { ushort p = c.hl(); c.a = c.bus.read8(p); c.set_hl(cast(ushort)(p + 1)); break; }
        case 0x3A: { ushort p = c.hl(); c.a = c.bus.read8(p); c.set_hl(cast(ushort)(p - 1)); break; }

        // INC r16 / DEC r16
        case 0x03: case 0x13: case 0x23: case 0x33: {
            ubyte idx = (op >> 4) & 3;
            c.bus.tick_tcycles(4);
            set_r16(c, idx, cast(ushort)(get_r16(c, idx) + 1));
            break;
        }
        case 0x0B: case 0x1B: case 0x2B: case 0x3B: {
            ubyte idx = (op >> 4) & 3;
            c.bus.tick_tcycles(4);
            set_r16(c, idx, cast(ushort)(get_r16(c, idx) - 1));
            break;
        }

        // ADD HL, r16
        case 0x09: case 0x19: case 0x29: case 0x39:
            add_hl(c, get_r16(c, (op >> 4) & 3));
            break;

        // INC r8
        case 0x04: case 0x0C: case 0x14: case 0x1C:
        case 0x24: case 0x2C: case 0x34: case 0x3C: {
            ubyte r = (op >> 3) & 7;
            c.set_r8(r, inc8(c, c.get_r8(r)));
            break;
        }

        // DEC r8
        case 0x05: case 0x0D: case 0x15: case 0x1D:
        case 0x25: case 0x2D: case 0x35: case 0x3D: {
            ubyte r = (op >> 3) & 7;
            c.set_r8(r, dec8(c, c.get_r8(r)));
            break;
        }

        // LD r8, d8
        case 0x06: case 0x0E: case 0x16: case 0x1E:
        case 0x26: case 0x2E: case 0x36: case 0x3E: {
            ubyte r = (op >> 3) & 7;
            c.set_r8(r, c.fetch8());
            break;
        }

        case 0x08: { // LD (a16), SP
            ushort addr = c.fetch16();
            c.bus.write8(addr, cast(ubyte)(c.sp & 0xFF));
            c.bus.write8(cast(ushort)(addr + 1), cast(ubyte)(c.sp >> 8));
            break;
        }

        case 0x07: { // RLCA
            ubyte cy = (c.a >> 7) & 1;
            c.a = cast(ubyte)((c.a << 1) | cy);
            c.f = cy ? FLAG_C : 0;
            break;
        }
        case 0x0F: { // RRCA
            ubyte cy = c.a & 1;
            c.a = cast(ubyte)((c.a >> 1) | (cy << 7));
            c.f = cy ? FLAG_C : 0;
            break;
        }
        case 0x17: { // RLA
            ubyte cy = (c.a >> 7) & 1;
            c.a = cast(ubyte)((c.a << 1) | ((c.f & FLAG_C) ? 1 : 0));
            c.f = cy ? FLAG_C : 0;
            break;
        }
        case 0x1F: { // RRA
            ubyte cy = c.a & 1;
            c.a = cast(ubyte)((c.a >> 1) | ((c.f & FLAG_C) ? 0x80 : 0));
            c.f = cy ? FLAG_C : 0;
            break;
        }

        case 0x27: exec_daa(c); break; // DAA
        case 0x2F: // CPL
            c.a = cast(ubyte)(~c.a);
            c.f |= FLAG_N | FLAG_H;
            break;
        case 0x37: // SCF
            c.f = (c.f & FLAG_Z) | FLAG_C;
            break;
        case 0x3F: // CCF
            c.f = cast(ubyte)((c.f & FLAG_Z) | ((c.f & FLAG_C) ? 0 : FLAG_C));
            break;

        // JR r8 / JR cc, r8
        case 0x18: {
            byte e = cast(byte)c.fetch8();
            c.bus.tick_tcycles(4);
            c.pc = cast(ushort)(cast(int)c.pc + cast(int)e);
            break;
        }
        case 0x20: case 0x28: case 0x30: case 0x38: {
            byte e = cast(byte)c.fetch8();
            if (check_cond(c, (op >> 3) & 3)) {
                c.bus.tick_tcycles(4);
                c.pc = cast(ushort)(cast(int)c.pc + cast(int)e);
            }
            break;
        }

        // RET / RETI / RET cc
        case 0xC9:
            c.pc = c.pop16();
            c.bus.tick_tcycles(4);
            break;
        case 0xD9:
            c.pc = c.pop16();
            c.bus.tick_tcycles(4);
            c.ime = true;
            break;
        case 0xC0: case 0xC8: case 0xD0: case 0xD8:
            c.bus.tick_tcycles(4);
            if (check_cond(c, (op >> 3) & 3)) {
                c.pc = c.pop16();
                c.bus.tick_tcycles(4);
            }
            break;

        // POP r16
        case 0xC1: c.set_bc(c.pop16()); break;
        case 0xD1: c.set_de(c.pop16()); break;
        case 0xE1: c.set_hl(c.pop16()); break;
        case 0xF1: c.set_af(c.pop16()); break;

        // PUSH r16
        case 0xC5: c.bus.tick_tcycles(4); c.push16(c.bc()); break;
        case 0xD5: c.bus.tick_tcycles(4); c.push16(c.de()); break;
        case 0xE5: c.bus.tick_tcycles(4); c.push16(c.hl()); break;
        case 0xF5: c.bus.tick_tcycles(4); c.push16(c.af()); break;

        // JP a16 / JP cc, a16 / JP HL
        case 0xC3:
            c.pc = c.fetch16();
            c.bus.tick_tcycles(4);
            break;
        case 0xC2: case 0xCA: case 0xD2: case 0xDA: {
            ushort addr = c.fetch16();
            if (check_cond(c, (op >> 3) & 3)) {
                c.pc = addr;
                c.bus.tick_tcycles(4);
            }
            break;
        }
        case 0xE9:
            c.pc = c.hl();
            break;

        // CALL a16 / CALL cc, a16
        case 0xCD: {
            ushort addr = c.fetch16();
            c.bus.tick_tcycles(4);
            c.push16(c.pc);
            c.pc = addr;
            break;
        }
        case 0xC4: case 0xCC: case 0xD4: case 0xDC: {
            ushort addr = c.fetch16();
            if (check_cond(c, (op >> 3) & 3)) {
                c.bus.tick_tcycles(4);
                c.push16(c.pc);
                c.pc = addr;
            }
            break;
        }

        // RST n
        case 0xC7: case 0xCF: case 0xD7: case 0xDF:
        case 0xE7: case 0xEF: case 0xF7: case 0xFF:
            c.bus.tick_tcycles(4);
            c.push16(c.pc);
            c.pc = cast(ushort)(op & 0x38);
            break;

        // ALU A, d8
        case 0xC6: alu_add(c, c.fetch8(), false); break;
        case 0xCE: alu_add(c, c.fetch8(), true); break;
        case 0xD6: alu_sub(c, c.fetch8(), false); break;
        case 0xDE: alu_sub(c, c.fetch8(), true); break;
        case 0xE6: alu_and(c, c.fetch8()); break;
        case 0xEE: alu_xor(c, c.fetch8()); break;
        case 0xF6: alu_or(c, c.fetch8()); break;
        case 0xFE: alu_cp(c, c.fetch8()); break;

        // CB prefix
        case 0xCB:
            exec_cb(c);
            break;

        // High RAM / I/O & SP ops
        case 0xE0: {
            ushort addr = cast(ushort)(0xFF00 + c.fetch8());
            c.bus.write8(addr, c.a);
            break;
        }
        case 0xF0: {
            ushort addr = cast(ushort)(0xFF00 + c.fetch8());
            c.a = c.bus.read8(addr);
            break;
        }
        case 0xE2: c.bus.write8(cast(ushort)(0xFF00 + c.c), c.a); break;
        case 0xF2: c.a = c.bus.read8(cast(ushort)(0xFF00 + c.c)); break;

        case 0xEA: c.bus.write8(c.fetch16(), c.a); break;
        case 0xFA: c.a = c.bus.read8(c.fetch16()); break;

        case 0xE8: { // ADD SP, r8
            byte e = cast(byte)c.fetch8();
            c.bus.tick_tcycles(8);
            c.sp = add_sp_e8(c, e);
            break;
        }
        case 0xF8: { // LD HL, SP+r8
            byte e = cast(byte)c.fetch8();
            c.bus.tick_tcycles(4);
            c.set_hl(add_sp_e8(c, e));
            break;
        }
        case 0xF9: // LD SP, HL
            c.bus.tick_tcycles(4);
            c.sp = c.hl();
            break;

        case 0xF3: // DI
            c.ime = false;
            c.ime_delay = 0;
            break;
        case 0xFB: // EI (delayed by 1 instruction)
            if (!c.ime && c.ime_delay == 0) {
                c.ime_delay = 1;
            }
            break;

        default: // Illegal opcodes act as NOP
            break;
    }

    if (enable_ime_after) c.ime = true;
}
