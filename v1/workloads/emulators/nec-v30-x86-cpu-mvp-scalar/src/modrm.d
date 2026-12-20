module modrm;

import cpu;

struct ModRM {
    ubyte mod;
    ubyte reg;
    ubyte rm;
    bool isMem;
    ushort seg;
    ushort off;
}

// Decode 16-bit x86 ModR/M byte + optional disp8/disp16 into segmented EA (SS: for BP, DS: otherwise,
// overridable by any active ES:/CS:/SS:/DS: segment override prefix).
ModRM decodeModRM(ref V30CPU c) nothrow @nogc {
    ubyte b = c.fetch8();
    ModRM m;
    m.mod = (b >> 6) & 3;
    m.reg = (b >> 3) & 7;
    m.rm  = b & 7;

    if (m.mod == 3) {
        m.isMem = false;
        m.seg = 0;
        m.off = 0;
        return m;
    }

    m.isMem = true;
    uint defSeg = SEG_DS;
    ushort ea = 0;

    if (m.mod == 0 && m.rm == 6) {
        ea = c.fetch16();
    } else {
        final switch (m.rm) {
        case 0: ea = cast(ushort)(c.regs[REG_BX] + c.regs[REG_SI]); break;
        case 1: ea = cast(ushort)(c.regs[REG_BX] + c.regs[REG_DI]); break;
        case 2: ea = cast(ushort)(c.regs[REG_BP] + c.regs[REG_SI]); defSeg = SEG_SS; break;
        case 3: ea = cast(ushort)(c.regs[REG_BP] + c.regs[REG_DI]); defSeg = SEG_SS; break;
        case 4: ea = c.regs[REG_SI]; break;
        case 5: ea = c.regs[REG_DI]; break;
        case 6: ea = c.regs[REG_BP]; defSeg = SEG_SS; break;
        case 7: ea = c.regs[REG_BX]; break;
        }
        if (m.mod == 1) {
            short disp8 = cast(byte)c.fetch8();
            ea = cast(ushort)(ea + disp8);
        } else if (m.mod == 2) {
            ushort disp16 = c.fetch16();
            ea = cast(ushort)(ea + disp16);
        }
    }

    m.seg = c.effSeg(defSeg);
    m.off = ea;
    return m;
}

ubyte readRM8(ref V30CPU c, const ref ModRM m) nothrow @nogc {
    if (!m.isMem) return c.getReg8(m.rm);
    return c.read8(m.seg, m.off);
}

void writeRM8(ref V30CPU c, const ref ModRM m, ubyte val) nothrow @nogc {
    if (!m.isMem) c.setReg8(m.rm, val);
    else c.write8(m.seg, m.off, val);
}

ushort readRM16(ref V30CPU c, const ref ModRM m) nothrow @nogc {
    if (!m.isMem) return c.regs[m.rm];
    return c.read16(m.seg, m.off);
}

void writeRM16(ref V30CPU c, const ref ModRM m, ushort val) nothrow @nogc {
    if (!m.isMem) c.regs[m.rm] = val;
    else c.write16(m.seg, m.off, val);
}
