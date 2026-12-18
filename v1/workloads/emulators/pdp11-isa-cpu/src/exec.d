module exec;

import cpu;
import addr;

@nogc nothrow:

void doTrap(Pdp11Cpu* c, ushort vec) {
    c.push16(c.psw);
    c.push16(c.r[7]);
    c.r[7] = c.read16(vec);
    c.psw = c.read16(cast(ushort)(vec + 2));
    c.cycles += 5;
}

bool evalBranch(Pdp11Cpu* c, uint code) {
    bool n = (c.psw & PSW_N) != 0;
    bool z = (c.psw & PSW_Z) != 0;
    bool v = (c.psw & PSW_V) != 0;
    bool cy = (c.psw & PSW_C) != 0;
    switch (code) {
        case 0x01: return true;             // BR
        case 0x02: return !z;               // BNE
        case 0x03: return z;                // BEQ
        case 0x04: return !(n ^ v);         // BGE
        case 0x05: return (n ^ v);          // BLT
        case 0x06: return !z && !(n ^ v);   // BGT
        case 0x07: return z || (n ^ v);     // BLE
        case 0x80: return !n;               // BPL
        case 0x81: return n;                // BMI
        case 0x82: return !cy && !z;        // BHI
        case 0x83: return cy || z;          // BLOS
        case 0x84: return !v;               // BVC
        case 0x85: return v;                // BVS
        case 0x86: return !cy;              // BCC / BHIS
        case 0x87: return cy;               // BCS / BLO
        default: return false;
    }
}

void execSingleOp(Pdp11Cpu* c, ushort instr) {
    bool is_byte = (instr & 0x8000) != 0;
    uint op = (instr >> 6) & 0x3F;
    ubyte dst_spec = cast(ubyte)(instr & 0x3F);

    if (!is_byte && op == 0x01) { // JMP
        OperandLoc loc = resolveOperand(c, dst_spec, false);
        if (!loc.is_reg) c.r[7] = loc.addr;
        return;
    }
    if (!is_byte && op == 0x03) { // SWAB
        OperandLoc loc = resolveOperand(c, dst_spec, false);
        ushort v = loadOperand(c, loc, false);
        ushort r = cast(ushort)(((v & 0x00FF) << 8) | ((v >> 8) & 0x00FF));
        c.setFlag(PSW_V, false);
        c.setFlag(PSW_C, false);
        c.setNZ8(cast(ubyte)(r & 0xFF));
        storeOperand(c, loc, r, false);
        return;
    }

    OperandLoc loc = resolveOperand(c, dst_spec, is_byte);
    ushort v = loadOperand(c, loc, is_byte);
    ushort mask = is_byte ? 0x00FF : 0xFFFF;
    ushort msb = is_byte ? 0x0080 : 0x8000;
    ushort res = v;

    switch (op) {
        case 0x28: // CLR / CLRB
            res = 0;
            c.setFlag(PSW_N | PSW_V | PSW_C, false);
            c.setFlag(PSW_Z, true);
            storeOperand(c, loc, res, is_byte);
            break;
        case 0x29: // COM / COMB
            res = cast(ushort)((~v) & mask);
            c.setFlag(PSW_V, false);
            c.setFlag(PSW_C, true);
            if (is_byte) c.setNZ8(cast(ubyte)res); else c.setNZ16(res);
            storeOperand(c, loc, res, is_byte);
            break;
        case 0x2A: // INC / INCB
            res = cast(ushort)((v + 1) & mask);
            c.setFlag(PSW_V, v == (msb - 1));
            if (is_byte) c.setNZ8(cast(ubyte)res); else c.setNZ16(res);
            storeOperand(c, loc, res, is_byte);
            break;
        case 0x2B: // DEC / DECB
            res = cast(ushort)((v - 1) & mask);
            c.setFlag(PSW_V, v == msb);
            if (is_byte) c.setNZ8(cast(ubyte)res); else c.setNZ16(res);
            storeOperand(c, loc, res, is_byte);
            break;
        case 0x2C: // NEG / NEGB
            res = cast(ushort)((0 - v) & mask);
            c.setFlag(PSW_V, v == msb);
            c.setFlag(PSW_C, res != 0);
            if (is_byte) c.setNZ8(cast(ubyte)res); else c.setNZ16(res);
            storeOperand(c, loc, res, is_byte);
            break;
        case 0x2D: { // ADC / ADCB
            ushort cy = (c.psw & PSW_C) ? 1 : 0;
            res = cast(ushort)((v + cy) & mask);
            c.setFlag(PSW_V, cy != 0 && v == (msb - 1));
            c.setFlag(PSW_C, cy != 0 && res == 0);
            if (is_byte) c.setNZ8(cast(ubyte)res); else c.setNZ16(res);
            storeOperand(c, loc, res, is_byte);
            break;
        }
        case 0x2E: { // SBC / SBCB
            ushort cy = (c.psw & PSW_C) ? 1 : 0;
            res = cast(ushort)((v - cy) & mask);
            c.setFlag(PSW_V, cy != 0 && v == msb);
            c.setFlag(PSW_C, cy != 0 && v == 0);
            if (is_byte) c.setNZ8(cast(ubyte)res); else c.setNZ16(res);
            storeOperand(c, loc, res, is_byte);
            break;
        }
        case 0x2F: // TST / TSTB
            c.setFlag(PSW_V | PSW_C, false);
            if (is_byte) c.setNZ8(cast(ubyte)v); else c.setNZ16(v);
            break;
        case 0x30: { // ROR / RORB
            bool old_c = (c.psw & PSW_C) != 0;
            bool new_c = (v & 1) != 0;
            res = cast(ushort)((v >> 1) | (old_c ? msb : 0));
            c.setFlag(PSW_C, new_c);
            if (is_byte) c.setNZ8(cast(ubyte)res); else c.setNZ16(res);
            bool n = (c.psw & PSW_N) != 0;
            c.setFlag(PSW_V, n ^ new_c);
            storeOperand(c, loc, res, is_byte);
            break;
        }
        case 0x31: { // ROL / ROLB
            bool old_c = (c.psw & PSW_C) != 0;
            bool new_c = (v & msb) != 0;
            res = cast(ushort)(((v << 1) | (old_c ? 1 : 0)) & mask);
            c.setFlag(PSW_C, new_c);
            if (is_byte) c.setNZ8(cast(ubyte)res); else c.setNZ16(res);
            bool n = (c.psw & PSW_N) != 0;
            c.setFlag(PSW_V, n ^ new_c);
            storeOperand(c, loc, res, is_byte);
            break;
        }
        case 0x32: { // ASR / ASRB
            bool new_c = (v & 1) != 0;
            res = cast(ushort)((v >> 1) | (v & msb));
            c.setFlag(PSW_C, new_c);
            if (is_byte) c.setNZ8(cast(ubyte)res); else c.setNZ16(res);
            bool n = (c.psw & PSW_N) != 0;
            c.setFlag(PSW_V, n ^ new_c);
            storeOperand(c, loc, res, is_byte);
            break;
        }
        case 0x33: { // ASL / ASLB
            bool new_c = (v & msb) != 0;
            res = cast(ushort)((v << 1) & mask);
            c.setFlag(PSW_C, new_c);
            if (is_byte) c.setNZ8(cast(ubyte)res); else c.setNZ16(res);
            bool n = (c.psw & PSW_N) != 0;
            c.setFlag(PSW_V, n ^ new_c);
            storeOperand(c, loc, res, is_byte);
            break;
        }
        case 0x37: // SXT (word only)
            if (!is_byte) {
                res = (c.psw & PSW_N) ? 0xFFFF : 0x0000;
                c.setFlag(PSW_Z, res == 0);
                c.setFlag(PSW_V, false);
                storeOperand(c, loc, res, false);
            }
            break;
        default:
            c.halted = true;
            break;
    }
}

void execEis(Pdp11Cpu* c, ushort instr) {
    uint sub = (instr >> 9) & 0x7;
    ubyte reg = cast(ubyte)((instr >> 6) & 7);
    OperandLoc loc = resolveOperand(c, cast(ubyte)(instr & 0x3F), false);

    switch (sub) {
        case 0: { // MUL
            int a = cast(short)c.r[reg];
            int b = cast(short)loadOperand(c, loc, false);
            int p = a * b;
            c.r[reg] = cast(ushort)((p >> 16) & 0xFFFF);
            c.r[reg | 1] = cast(ushort)(p & 0xFFFF);
            c.setFlag(PSW_N, p < 0);
            c.setFlag(PSW_Z, p == 0);
            c.setFlag(PSW_V, false);
            c.setFlag(PSW_C, p < -32768 || p > 32767);
            c.cycles += 12;
            break;
        }
        case 1: { // DIV
            int hi = cast(short)c.r[reg];
            uint lo = c.r[reg | 1];
            int dividend = (hi << 16) | cast(int)lo;
            int divisor = cast(short)loadOperand(c, loc, false);
            if (divisor == 0) {
                c.setFlag(PSW_V | PSW_C, true);
            } else {
                int q = dividend / divisor;
                int rem = dividend % divisor;
                if (q < -32768 || q > 32767) {
                    c.setFlag(PSW_V, true);
                    c.setFlag(PSW_C, false);
                } else {
                    c.r[reg] = cast(ushort)q;
                    c.r[reg | 1] = cast(ushort)rem;
                    c.setFlag(PSW_N, q < 0);
                    c.setFlag(PSW_Z, q == 0);
                    c.setFlag(PSW_V | PSW_C, false);
                }
            }
            c.cycles += 18;
            break;
        }
        case 2: { // ASH
            int shift = cast(int)(loadOperand(c, loc, false) & 0x3F);
            if (shift & 0x20) shift -= 64;
            int val = cast(short)c.r[reg];
            int res = val;
            bool carry = false;
            if (shift > 0) {
                int s = (shift > 16) ? 16 : shift;
                res = val << s;
                carry = ((val << (s - 1)) & 0x8000) != 0;
                int back = cast(short)(res & 0xFFFF) >> s;
                c.setFlag(PSW_V, back != val);
            } else if (shift < 0) {
                int s = (-shift > 16) ? 16 : -shift;
                carry = ((val >> (s - 1)) & 1) != 0;
                res = val >> s;
                c.setFlag(PSW_V, false);
            } else {
                c.setFlag(PSW_V, false);
            }
            ushort ures = cast(ushort)(res & 0xFFFF);
            c.r[reg] = ures;
            c.setNZ16(ures);
            c.setFlag(PSW_C, carry);
            c.cycles += 4;
            break;
        }
        case 3: { // ASHC
            int shift = cast(int)(loadOperand(c, loc, false) & 0x3F);
            if (shift & 0x20) shift -= 64;
            int val = (cast(int)cast(short)c.r[reg] << 16) | cast(int)c.r[reg | 1];
            int res = val;
            bool carry = false;
            if (shift > 0) {
                int s = (shift > 32) ? 32 : shift;
                carry = s <= 32 && ((cast(uint)val >> (32 - s)) & 1) != 0;
                res = (s == 32) ? 0 : (val << s);
                c.setFlag(PSW_V, ((val ^ res) & 0x80000000) != 0);
            } else if (shift < 0) {
                int s = (-shift > 32) ? 32 : -shift;
                carry = ((val >> (s - 1)) & 1) != 0;
                res = (s == 32) ? ((val < 0) ? -1 : 0) : (val >> s);
                c.setFlag(PSW_V, false);
            } else {
                c.setFlag(PSW_V, false);
            }
            c.r[reg] = cast(ushort)((res >> 16) & 0xFFFF);
            c.r[reg | 1] = cast(ushort)(res & 0xFFFF);
            c.setFlag(PSW_N, (res & 0x80000000) != 0);
            c.setFlag(PSW_Z, res == 0);
            c.setFlag(PSW_C, carry);
            c.cycles += 6;
            break;
        }
        case 4: { // XOR
            ushort d = loadOperand(c, loc, false);
            ushort res = cast(ushort)(c.r[reg] ^ d);
            c.setFlag(PSW_V, false);
            c.setNZ16(res);
            storeOperand(c, loc, res, false);
            break;
        }
        case 7: { // SOB
            c.r[reg] = cast(ushort)(c.r[reg] - 1);
            if (c.r[reg] != 0) {
                ushort off = cast(ushort)((instr & 0x3F) << 1);
                c.r[7] = cast(ushort)(c.r[7] - off);
            }
            c.cycles += 2;
            break;
        }
        default:
            c.halted = true;
            break;
    }
}

bool step(Pdp11Cpu* c) {
    if (c.halted) return false;
    ushort instr = c.fetch16();
    c.instrs += 1;

    uint op4 = (instr >> 12) & 0xF;
    if (op4 != 0 && op4 != 7 && op4 != 8) {
        // Double-operand instructions
        bool is_byte = (instr & 0x8000) != 0;
        uint op3 = op4 & 0x7;
        ubyte src_spec = cast(ubyte)((instr >> 6) & 0x3F);
        ubyte dst_spec = cast(ubyte)(instr & 0x3F);

        OperandLoc src_loc = resolveOperand(c, src_spec, is_byte);
        OperandLoc dst_loc = resolveOperand(c, dst_spec, is_byte);
        ushort s = loadOperand(c, src_loc, is_byte);

        if (op3 == 1) { // MOV / MOVB
            c.setFlag(PSW_V, false);
            if (is_byte) c.setNZ8(cast(ubyte)s); else c.setNZ16(s);
            storeOperand(c, dst_loc, s, is_byte, true);
            return true;
        }

        ushort d = loadOperand(c, dst_loc, is_byte);
        switch (op3) {
            case 2: { // CMP / CMPB (src - dst)
                int diff = cast(int)s - cast(int)d;
                ushort mask = is_byte ? 0x00FF : 0xFFFF;
                ushort msb = is_byte ? 0x0080 : 0x8000;
                ushort r = cast(ushort)(diff & mask);
                c.setFlag(PSW_C, s < d);
                c.setFlag(PSW_V, (((s ^ d) & (s ^ r)) & msb) != 0);
                if (is_byte) c.setNZ8(cast(ubyte)r); else c.setNZ16(r);
                break;
            }
            case 3: { // BIT / BITB
                ushort r = cast(ushort)(s & d);
                c.setFlag(PSW_V, false);
                if (is_byte) c.setNZ8(cast(ubyte)r); else c.setNZ16(r);
                break;
            }
            case 4: { // BIC / BICB
                ushort r = cast(ushort)(d & (~s));
                c.setFlag(PSW_V, false);
                if (is_byte) c.setNZ8(cast(ubyte)r); else c.setNZ16(r);
                storeOperand(c, dst_loc, r, is_byte);
                break;
            }
            case 5: { // BIS / BISB
                ushort r = cast(ushort)(d | s);
                c.setFlag(PSW_V, false);
                if (is_byte) c.setNZ8(cast(ubyte)r); else c.setNZ16(r);
                storeOperand(c, dst_loc, r, is_byte);
                break;
            }
            case 6: { // ADD (word) or SUB (word, op4==14)
                if (!is_byte) {
                    uint sum = cast(uint)d + cast(uint)s;
                    ushort r = cast(ushort)(sum & 0xFFFF);
                    c.setFlag(PSW_C, sum > 0xFFFF);
                    c.setFlag(PSW_V, (((d ^ r) & (s ^ r)) & 0x8000) != 0);
                    c.setNZ16(r);
                    storeOperand(c, dst_loc, r, false);
                } else {
                    int diff = cast(int)d - cast(int)s;
                    ushort r = cast(ushort)(diff & 0xFFFF);
                    c.setFlag(PSW_C, d < s);
                    c.setFlag(PSW_V, (((d ^ s) & (d ^ r)) & 0x8000) != 0);
                    c.setNZ16(r);
                    storeOperand(c, dst_loc, r, false);
                }
                break;
            }
            default:
                c.halted = true;
                break;
        }
        return !c.halted;
    }

    if (op4 == 7) {
        execEis(c, instr);
        return !c.halted;
    }

    // Branches & EMT/TRAP (0x8000..0x8FFF and 0x0100..0x07FF)
    uint high8 = (instr >> 8) & 0xFF;
    if (high8 == 0x88) { // EMT
        doTrap(c, 0x0018);
        return true;
    }
    if (high8 == 0x89) { // TRAP
        doTrap(c, 0x0022);
        return true;
    }
    if ((high8 >= 0x01 && high8 <= 0x07) || (high8 >= 0x80 && high8 <= 0x87)) {
        if (evalBranch(c, high8)) {
            byte off = cast(byte)(instr & 0xFF);
            c.r[7] = cast(ushort)(c.r[7] + (cast(short)off * 2));
        }
        c.cycles += 2;
        return true;
    }

    // RTS R (0x0080..0x0087)
    if ((instr & 0xFFF8) == 0x0080) {
        ubyte reg = cast(ubyte)(instr & 7);
        c.r[7] = c.r[reg];
        c.r[reg] = c.pop16();
        c.cycles += 3;
        return true;
    }

    // Single-operand (0x0A00..0x0FFF, 0x8A00..0x8FFF, 0x0040..0x007F JMP, 0x00C0..0x00FF SWAB)
    if ((high8 >= 0x0A && high8 <= 0x0F) ||
        (high8 >= 0x8A && high8 <= 0x8F) ||
        (instr >= 0x0040 && instr <= 0x007F) ||
        (instr >= 0x00C0 && instr <= 0x00FF)) {
        execSingleOp(c, instr);
        return !c.halted;
    }

    // JSR R, dst (0x0800..0x09FF)
    if ((instr & 0xFE00) == 0x0800) {
        ubyte reg = cast(ubyte)((instr >> 6) & 7);
        OperandLoc dst = resolveOperand(c, cast(ubyte)(instr & 0x3F), false);
        c.push16(c.r[reg]);
        c.r[reg] = c.r[7];
        c.r[7] = dst.addr;
        c.cycles += 3;
        return true;
    }

    // RTS R (0x0080..0x0087) -> note above check >=0x0040; handle 0x0080..0x00FF? Wait: let's check order!
    // Wait: 0x0040..0x007F is JMP! 0x0080..0x0087 is RTS! 0x00C0..0x00FF is SWAB!
    // Let's fix the order below so 0x0080..0x0087 isn't caught by single-op!
    switch (instr) {
        case 0x0000: // HALT
            c.halted = true;
            break;
        case 0x0001: // WAIT
            c.cycles += 1;
            break;
        case 0x0002: // RTI
        case 0x0006: // RTT
            c.r[7] = c.pop16();
            c.psw = c.pop16();
            break;
        case 0x0003: // BPT
            doTrap(c, 0x000E);
            break;
        case 0x0004: // IOT
            doTrap(c, 0x0010);
            break;
        case 0x0005: // RESET
            c.cycles += 5;
            break;
        default:
            if ((instr & 0xFFE0) == 0x00A0) { // Condition code clear/set
                ushort mask = instr & 0x000F;
                c.setFlag(mask, (instr & 0x0010) != 0);
            } else {
                c.halted = true;
            }
            break;
    }
    return !c.halted;
}

uint run(Pdp11Cpu* c, uint max_instrs) {
    uint n = 0;
    while (n < max_instrs && step(c)) {
        n += 1;
    }
    return n;
}
