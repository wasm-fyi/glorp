module alu;

import cpu;

// Standard x86 8-bit ALU ops (0=ADD, 1=OR, 2=ADC, 3=SBB, 4=AND, 5=SUB, 6=XOR, 7=CMP)
ubyte alu8(ref V30CPU c, uint op, ubyte a, ubyte b) nothrow @nogc {
    uint res = 0;
    uint cf = c.getFlag(FL_CF) ? 1 : 0;

    final switch (op & 7) {
    case 0: // ADD
        res = cast(uint)a + cast(uint)b;
        c.setFlag(FL_CF, res > 0xFF);
        c.setFlag(FL_AF, ((a ^ b ^ res) & 0x10) != 0);
        c.setFlag(FL_OF, ((~(a ^ b) & (a ^ res)) & 0x80) != 0);
        c.setSZP8(cast(ubyte)res);
        return cast(ubyte)res;

    case 1: // OR
        res = a | b;
        c.setFlag(FL_CF | FL_OF | FL_AF, false);
        c.setSZP8(cast(ubyte)res);
        return cast(ubyte)res;

    case 2: // ADC
        res = cast(uint)a + cast(uint)b + cf;
        c.setFlag(FL_CF, res > 0xFF);
        c.setFlag(FL_AF, ((a ^ b ^ res) & 0x10) != 0);
        c.setFlag(FL_OF, ((~(a ^ b) & (a ^ res)) & 0x80) != 0);
        c.setSZP8(cast(ubyte)res);
        return cast(ubyte)res;

    case 3: // SBB
        res = cast(uint)a - cast(uint)b - cf;
        c.setFlag(FL_CF, cast(uint)a < cast(uint)b + cf);
        c.setFlag(FL_AF, ((a ^ b ^ res) & 0x10) != 0);
        c.setFlag(FL_OF, (((a ^ b) & (a ^ res)) & 0x80) != 0);
        c.setSZP8(cast(ubyte)res);
        return cast(ubyte)res;

    case 4: // AND
        res = a & b;
        c.setFlag(FL_CF | FL_OF | FL_AF, false);
        c.setSZP8(cast(ubyte)res);
        return cast(ubyte)res;

    case 5: // SUB
        res = cast(uint)a - cast(uint)b;
        c.setFlag(FL_CF, a < b);
        c.setFlag(FL_AF, ((a ^ b ^ res) & 0x10) != 0);
        c.setFlag(FL_OF, (((a ^ b) & (a ^ res)) & 0x80) != 0);
        c.setSZP8(cast(ubyte)res);
        return cast(ubyte)res;

    case 6: // XOR
        res = a ^ b;
        c.setFlag(FL_CF | FL_OF | FL_AF, false);
        c.setSZP8(cast(ubyte)res);
        return cast(ubyte)res;

    case 7: // CMP
        res = cast(uint)a - cast(uint)b;
        c.setFlag(FL_CF, a < b);
        c.setFlag(FL_AF, ((a ^ b ^ res) & 0x10) != 0);
        c.setFlag(FL_OF, (((a ^ b) & (a ^ res)) & 0x80) != 0);
        c.setSZP8(cast(ubyte)res);
        return a;
    }
}

// Standard x86 16-bit ALU ops
ushort alu16(ref V30CPU c, uint op, ushort a, ushort b) nothrow @nogc {
    uint res = 0;
    uint cf = c.getFlag(FL_CF) ? 1 : 0;

    final switch (op & 7) {
    case 0: // ADD
        res = cast(uint)a + cast(uint)b;
        c.setFlag(FL_CF, res > 0xFFFF);
        c.setFlag(FL_AF, ((a ^ b ^ res) & 0x10) != 0);
        c.setFlag(FL_OF, ((~(a ^ b) & (a ^ res)) & 0x8000) != 0);
        c.setSZP16(cast(ushort)res);
        return cast(ushort)res;

    case 1: // OR
        res = a | b;
        c.setFlag(FL_CF | FL_OF | FL_AF, false);
        c.setSZP16(cast(ushort)res);
        return cast(ushort)res;

    case 2: // ADC
        res = cast(uint)a + cast(uint)b + cf;
        c.setFlag(FL_CF, res > 0xFFFF);
        c.setFlag(FL_AF, ((a ^ b ^ res) & 0x10) != 0);
        c.setFlag(FL_OF, ((~(a ^ b) & (a ^ res)) & 0x8000) != 0);
        c.setSZP16(cast(ushort)res);
        return cast(ushort)res;

    case 3: // SBB
        res = cast(uint)a - cast(uint)b - cf;
        c.setFlag(FL_CF, cast(uint)a < cast(uint)b + cf);
        c.setFlag(FL_AF, ((a ^ b ^ res) & 0x10) != 0);
        c.setFlag(FL_OF, (((a ^ b) & (a ^ res)) & 0x8000) != 0);
        c.setSZP16(cast(ushort)res);
        return cast(ushort)res;

    case 4: // AND
        res = a & b;
        c.setFlag(FL_CF | FL_OF | FL_AF, false);
        c.setSZP16(cast(ushort)res);
        return cast(ushort)res;

    case 5: // SUB
        res = cast(uint)a - cast(uint)b;
        c.setFlag(FL_CF, a < b);
        c.setFlag(FL_AF, ((a ^ b ^ res) & 0x10) != 0);
        c.setFlag(FL_OF, (((a ^ b) & (a ^ res)) & 0x8000) != 0);
        c.setSZP16(cast(ushort)res);
        return cast(ushort)res;

    case 6: // XOR
        res = a ^ b;
        c.setFlag(FL_CF | FL_OF | FL_AF, false);
        c.setSZP16(cast(ushort)res);
        return cast(ushort)res;

    case 7: // CMP
        res = cast(uint)a - cast(uint)b;
        c.setFlag(FL_CF, a < b);
        c.setFlag(FL_AF, ((a ^ b ^ res) & 0x10) != 0);
        c.setFlag(FL_OF, (((a ^ b) & (a ^ res)) & 0x8000) != 0);
        c.setSZP16(cast(ushort)res);
        return a;
    }
}

// 8-bit shift/rotate engine (0=ROL, 1=ROR, 2=RCL, 3=RCR, 4=SHL, 5=SHR, 6=SHL, 7=SAR)
ubyte shift8(ref V30CPU c, uint op, ubyte val, uint count) nothrow @nogc {
    count &= 31; // NEC V30 / 80186 masks shift counts by 31
    if (count == 0) return val;

    uint v = val;
    uint cf = c.getFlag(FL_CF) ? 1 : 0;
    bool of = false;

    foreach (_; 0 .. count) {
        final switch (op & 7) {
        case 0: // ROL
            cf = (v >> 7) & 1;
            v = ((v << 1) | cf) & 0xFF;
            of = ((v >> 7) ^ cf) != 0;
            break;
        case 1: // ROR
            cf = v & 1;
            v = ((v >> 1) | (cf << 7)) & 0xFF;
            of = (((v >> 7) ^ (v >> 6)) & 1) != 0;
            break;
        case 2: // RCL
            uint ncf = (v >> 7) & 1;
            v = ((v << 1) | cf) & 0xFF;
            cf = ncf;
            of = ((v >> 7) ^ cf) != 0;
            break;
        case 3: // RCR
            uint ncf = v & 1;
            v = ((v >> 1) | (cf << 7)) & 0xFF;
            cf = ncf;
            of = (((v >> 7) ^ (v >> 6)) & 1) != 0;
            break;
        case 4: case 6: // SHL / SAL
            cf = (v >> 7) & 1;
            v = (v << 1) & 0xFF;
            of = ((v >> 7) ^ cf) != 0;
            break;
        case 5: // SHR
            of = (v & 0x80) != 0;
            cf = v & 1;
            v >>= 1;
            break;
        case 7: // SAR
            cf = v & 1;
            v = (v >> 1) | (v & 0x80);
            of = false;
            break;
        }
    }

    c.setFlag(FL_CF, cf != 0);
    if (count == 1) c.setFlag(FL_OF, of);
    if (op >= 4) c.setSZP8(cast(ubyte)v);
    return cast(ubyte)v;
}

// 16-bit shift/rotate engine
ushort shift16(ref V30CPU c, uint op, ushort val, uint count) nothrow @nogc {
    count &= 31;
    if (count == 0) return val;

    uint v = val;
    uint cf = c.getFlag(FL_CF) ? 1 : 0;
    bool of = false;

    foreach (_; 0 .. count) {
        final switch (op & 7) {
        case 0: // ROL
            cf = (v >> 15) & 1;
            v = ((v << 1) | cf) & 0xFFFF;
            of = ((v >> 15) ^ cf) != 0;
            break;
        case 1: // ROR
            cf = v & 1;
            v = ((v >> 1) | (cf << 15)) & 0xFFFF;
            of = (((v >> 15) ^ (v >> 14)) & 1) != 0;
            break;
        case 2: // RCL
            uint ncf = (v >> 15) & 1;
            v = ((v << 1) | cf) & 0xFFFF;
            cf = ncf;
            of = ((v >> 15) ^ cf) != 0;
            break;
        case 3: // RCR
            uint ncf = v & 1;
            v = ((v >> 1) | (cf << 15)) & 0xFFFF;
            cf = ncf;
            of = (((v >> 15) ^ (v >> 14)) & 1) != 0;
            break;
        case 4: case 6: // SHL / SAL
            cf = (v >> 15) & 1;
            v = (v << 1) & 0xFFFF;
            of = ((v >> 15) ^ cf) != 0;
            break;
        case 5: // SHR
            of = (v & 0x8000) != 0;
            cf = v & 1;
            v >>= 1;
            break;
        case 7: // SAR
            cf = v & 1;
            v = (v >> 1) | (v & 0x8000);
            of = false;
            break;
        }
    }

    c.setFlag(FL_CF, cf != 0);
    if (count == 1) c.setFlag(FL_OF, of);
    if (op >= 4) c.setSZP16(cast(ushort)v);
    return cast(ushort)v;
}

// ============================================================================
// Exact Intel 8086 / NEC V30 BCD & ASCII Adjust Instructions
// ============================================================================

void execDAA(ref V30CPU c) nothrow @nogc {
    c.bcdOpsCount++;
    ubyte oldAL = c.getReg8(0);
    bool oldCF = c.getFlag(FL_CF);
    ubyte al = oldAL;
    bool af = false;
    bool cf = oldCF;

    if (((al & 0x0F) > 9) || c.getFlag(FL_AF)) {
        uint tmp = cast(uint)al + 6;
        al = cast(ubyte)tmp;
        cf = oldCF || (tmp > 0xFF);
        af = true;
    }
    if (oldAL > 0x99 || oldCF) {
        al = cast(ubyte)(al + 0x60);
        cf = true;
    }

    c.setReg8(0, al);
    c.setFlag(FL_CF, cf);
    c.setFlag(FL_AF, af);
    c.setSZP8(al);
}

void execDAS(ref V30CPU c) nothrow @nogc {
    c.bcdOpsCount++;
    ubyte oldAL = c.getReg8(0);
    bool oldCF = c.getFlag(FL_CF);
    ubyte al = oldAL;
    bool af = false;
    bool cf = false;

    if (((al & 0x0F) > 9) || c.getFlag(FL_AF)) {
        int tmp = cast(int)al - 6;
        al = cast(ubyte)tmp;
        cf = oldCF || (tmp < 0);
        af = true;
    }
    if (oldAL > 0x99 || oldCF) {
        al = cast(ubyte)(al - 0x60);
        cf = true;
    }

    c.setReg8(0, al);
    c.setFlag(FL_CF, cf);
    c.setFlag(FL_AF, af);
    c.setSZP8(al);
}

void execAAA(ref V30CPU c) nothrow @nogc {
    c.bcdOpsCount++;
    ubyte al = c.getReg8(0);
    ubyte ah = c.getReg8(4);
    if (((al & 0x0F) > 9) || c.getFlag(FL_AF)) {
        al = cast(ubyte)((al + 6) & 0x0F);
        ah = cast(ubyte)(ah + 1);
        c.setFlag(FL_AF | FL_CF, true);
    } else {
        al &= 0x0F;
        c.setFlag(FL_AF | FL_CF, false);
    }
    c.setReg8(0, al);
    c.setReg8(4, ah);
}

void execAAS(ref V30CPU c) nothrow @nogc {
    c.bcdOpsCount++;
    ubyte al = c.getReg8(0);
    ubyte ah = c.getReg8(4);
    if (((al & 0x0F) > 9) || c.getFlag(FL_AF)) {
        al = cast(ubyte)((al - 6) & 0x0F);
        ah = cast(ubyte)(ah - 1);
        c.setFlag(FL_AF | FL_CF, true);
    } else {
        al &= 0x0F;
        c.setFlag(FL_AF | FL_CF, false);
    }
    c.setReg8(0, al);
    c.setReg8(4, ah);
}

void execAAM(ref V30CPU c, ubyte base) nothrow @nogc {
    c.bcdOpsCount++;
    if (base == 0) {
        c.doInt(0);
        return;
    }
    ubyte al = c.getReg8(0);
    ubyte ah = cast(ubyte)(al / base);
    ubyte nal = cast(ubyte)(al % base);
    c.setReg8(4, ah);
    c.setReg8(0, nal);
    c.setSZP8(nal);
}

void execAAD(ref V30CPU c, ubyte base) nothrow @nogc {
    c.bcdOpsCount++;
    ubyte al = c.getReg8(0);
    ubyte ah = c.getReg8(4);
    ubyte nal = cast(ubyte)((ah * base + al) & 0xFF);
    c.setReg8(0, nal);
    c.setReg8(4, 0);
    c.setSZP8(nal);
}

bool evalCond(const ref V30CPU c, uint cc) nothrow @nogc {
    bool of = c.getFlag(FL_OF);
    bool cf = c.getFlag(FL_CF);
    bool zf = c.getFlag(FL_ZF);
    bool sf = c.getFlag(FL_SF);
    bool pf = c.getFlag(FL_PF);
    final switch (cc & 0xF) {
    case 0x0: return of;
    case 0x1: return !of;
    case 0x2: return cf;
    case 0x3: return !cf;
    case 0x4: return zf;
    case 0x5: return !zf;
    case 0x6: return cf || zf;
    case 0x7: return !cf && !zf;
    case 0x8: return sf;
    case 0x9: return !sf;
    case 0xA: return pf;
    case 0xB: return !pf;
    case 0xC: return sf != of;
    case 0xD: return sf == of;
    case 0xE: return zf || (sf != of);
    case 0xF: return !zf && (sf == of);
    }
}
