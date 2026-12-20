module addr;

import cpu;

@nogc nothrow:

struct OperandLoc {
    bool is_reg;
    ubyte reg;
    ushort addr;
}

OperandLoc resolveOperand(Pdp11Cpu* c, ubyte spec, bool is_byte) {
    ubyte mode = cast(ubyte)((spec >> 3) & 7);
    ubyte reg = cast(ubyte)(spec & 7);
    ushort step = (is_byte && reg < 6) ? 1 : 2;
    OperandLoc loc;
    loc.is_reg = false;
    loc.reg = reg;
    loc.addr = 0;

    switch (mode) {
        case 0: // R
            loc.is_reg = true;
            break;
        case 1: // (R)
            loc.addr = c.r[reg];
            c.cycles += 1;
            break;
        case 2: // (R)+ or #imm
            loc.addr = c.r[reg];
            c.r[reg] = cast(ushort)(c.r[reg] + step);
            c.cycles += 1;
            break;
        case 3: { // @(R)+ or @#abs
            ushort ptr = c.r[reg];
            c.r[reg] = cast(ushort)(c.r[reg] + 2);
            loc.addr = c.read16(ptr);
            c.cycles += 1;
            break;
        }
        case 4: // -(R)
            c.r[reg] = cast(ushort)(c.r[reg] - step);
            loc.addr = c.r[reg];
            c.cycles += 1;
            break;
        case 5: { // @-(R)
            c.r[reg] = cast(ushort)(c.r[reg] - 2);
            loc.addr = c.read16(c.r[reg]);
            c.cycles += 1;
            break;
        }
        case 6: { // X(R) or X(PC)
            ushort disp = c.fetch16();
            loc.addr = cast(ushort)(c.r[reg] + disp);
            c.cycles += 1;
            break;
        }
        case 7: { // @X(R) or @X(PC)
            ushort disp = c.fetch16();
            ushort ptr = cast(ushort)(c.r[reg] + disp);
            loc.addr = c.read16(ptr);
            c.cycles += 2;
            break;
        }
        default:
            break;
    }
    return loc;
}

ushort loadOperand(Pdp11Cpu* c, OperandLoc loc, bool is_byte) {
    if (loc.is_reg) {
        return is_byte ? (c.r[loc.reg] & 0x00FF) : c.r[loc.reg];
    }
    return is_byte ? c.read8(loc.addr) : c.read16(loc.addr);
}

void storeOperand(Pdp11Cpu* c, OperandLoc loc, ushort val, bool is_byte, bool sign_ext_reg = false) {
    if (loc.is_reg) {
        if (is_byte) {
            if (sign_ext_reg) {
                c.r[loc.reg] = cast(ushort) cast(short) cast(byte)(val & 0xFF);
            } else {
                c.r[loc.reg] = cast(ushort)((c.r[loc.reg] & 0xFF00) | (val & 0x00FF));
            }
        } else {
            c.r[loc.reg] = val;
        }
        return;
    }
    if (is_byte) {
        c.write8(loc.addr, cast(ubyte)(val & 0xFF));
    } else {
        c.write16(loc.addr, val);
    }
}
