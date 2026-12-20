module exec;

import cpu;
import modrm;
import alu;

private void execStringOp(ref V30CPU c, ubyte op) nothrow @nogc {
    short step8  = c.getFlag(FL_DF) ? -1 : 1;
    short step16 = c.getFlag(FL_DF) ? -2 : 2;
    ushort srcSeg = c.effSeg(SEG_DS);
    ushort dstSeg = c.segs[SEG_ES];

    bool hasRep = c.repMode != REP_NONE;
    uint maxIter = hasRep ? c.regs[REG_CX] : 1;
    if (hasRep && maxIter == 0) return;

    while (true) {
        if (hasRep) c.repOpsCount++;
        switch (op) {
        case 0xA4: // MOVSB
            c.write8(dstSeg, c.regs[REG_DI], c.read8(srcSeg, c.regs[REG_SI]));
            c.regs[REG_SI] = cast(ushort)(c.regs[REG_SI] + step8);
            c.regs[REG_DI] = cast(ushort)(c.regs[REG_DI] + step8);
            break;
        case 0xA5: // MOVSW
            c.write16(dstSeg, c.regs[REG_DI], c.read16(srcSeg, c.regs[REG_SI]));
            c.regs[REG_SI] = cast(ushort)(c.regs[REG_SI] + step16);
            c.regs[REG_DI] = cast(ushort)(c.regs[REG_DI] + step16);
            break;
        case 0xA6: { // CMPSB
            ubyte a = c.read8(srcSeg, c.regs[REG_SI]);
            ubyte b = c.read8(dstSeg, c.regs[REG_DI]);
            alu8(c, 7, a, b);
            c.regs[REG_SI] = cast(ushort)(c.regs[REG_SI] + step8);
            c.regs[REG_DI] = cast(ushort)(c.regs[REG_DI] + step8);
            break;
        }
        case 0xA7: { // CMPSW
            ushort a = c.read16(srcSeg, c.regs[REG_SI]);
            ushort b = c.read16(dstSeg, c.regs[REG_DI]);
            alu16(c, 7, a, b);
            c.regs[REG_SI] = cast(ushort)(c.regs[REG_SI] + step16);
            c.regs[REG_DI] = cast(ushort)(c.regs[REG_DI] + step16);
            break;
        }
        case 0xAA: // STOSB
            c.write8(dstSeg, c.regs[REG_DI], c.getReg8(0));
            c.regs[REG_DI] = cast(ushort)(c.regs[REG_DI] + step8);
            break;
        case 0xAB: // STOSW
            c.write16(dstSeg, c.regs[REG_DI], c.regs[REG_AX]);
            c.regs[REG_DI] = cast(ushort)(c.regs[REG_DI] + step16);
            break;
        case 0xAC: // LODSB
            c.setReg8(0, c.read8(srcSeg, c.regs[REG_SI]));
            c.regs[REG_SI] = cast(ushort)(c.regs[REG_SI] + step8);
            break;
        case 0xAD: // LODSW
            c.regs[REG_AX] = c.read16(srcSeg, c.regs[REG_SI]);
            c.regs[REG_SI] = cast(ushort)(c.regs[REG_SI] + step16);
            break;
        case 0xAE: { // SCASB
            ubyte b = c.read8(dstSeg, c.regs[REG_DI]);
            alu8(c, 7, c.getReg8(0), b);
            c.regs[REG_DI] = cast(ushort)(c.regs[REG_DI] + step8);
            break;
        }
        case 0xAF: { // SCASW
            ushort b = c.read16(dstSeg, c.regs[REG_DI]);
            alu16(c, 7, c.regs[REG_AX], b);
            c.regs[REG_DI] = cast(ushort)(c.regs[REG_DI] + step16);
            break;
        }
        default:
            break;
        }

        if (!hasRep) break;
        c.regs[REG_CX] = cast(ushort)(c.regs[REG_CX] - 1);
        if (c.regs[REG_CX] == 0) break;

        // CMPS / SCAS check ZF against REPZ / REPNZ termination condition
        if (op == 0xA6 || op == 0xA7 || op == 0xAE || op == 0xAF) {
            bool zf = c.getFlag(FL_ZF);
            if (c.repMode == REP_Z && !zf) break;
            if (c.repMode == REP_NZ && zf) break;
        }
    }
}

void v30Step(ref V30CPU c) nothrow @nogc {
    if (c.halted) return;

    c.segOverride = SEG_NONE;
    c.repMode = REP_NONE;

    // Decode zero or more instruction prefixes (segment overrides, REPZ/REPNZ, LOCK)
    ubyte op = 0;
    foreach (_; 0 .. 8) {
        op = c.fetch8();
        if (op == 0x26) { c.segOverride = SEG_ES; c.segOvCount++; continue; }
        if (op == 0x2E) { c.segOverride = SEG_CS; c.segOvCount++; continue; }
        if (op == 0x36) { c.segOverride = SEG_SS; c.segOvCount++; continue; }
        if (op == 0x3E) { c.segOverride = SEG_DS; c.segOvCount++; continue; }
        if (op == 0xF2) { c.repMode = REP_NZ; continue; }
        if (op == 0xF3) { c.repMode = REP_Z; continue; }
        if (op == 0xF0) { continue; } // LOCK
        break;
    }

    c.insnCount++;

    // 0x00 .. 0x3F: Primary ALU matrix + segment PUSH/POP + BCD/ASCII adjust
    if (op < 0x40) {
        uint aluOp = (op >> 3) & 7;
        uint sub   = op & 7;
        if (sub < 6) {
            final switch (sub) {
            case 0: { // op r/m8, r8
                auto m = decodeModRM(c);
                ubyte res = alu8(c, aluOp, readRM8(c, m), c.getReg8(m.reg));
                if (aluOp != 7) writeRM8(c, m, res);
                return;
            }
            case 1: { // op r/m16, r16
                auto m = decodeModRM(c);
                ushort res = alu16(c, aluOp, readRM16(c, m), c.regs[m.reg]);
                if (aluOp != 7) writeRM16(c, m, res);
                return;
            }
            case 2: { // op r8, r/m8
                auto m = decodeModRM(c);
                ubyte res = alu8(c, aluOp, c.getReg8(m.reg), readRM8(c, m));
                if (aluOp != 7) c.setReg8(m.reg, res);
                return;
            }
            case 3: { // op r16, r/m16
                auto m = decodeModRM(c);
                ushort res = alu16(c, aluOp, c.regs[m.reg], readRM16(c, m));
                if (aluOp != 7) c.regs[m.reg] = res;
                return;
            }
            case 4: { // op AL, imm8
                ubyte imm = c.fetch8();
                ubyte res = alu8(c, aluOp, c.getReg8(0), imm);
                if (aluOp != 7) c.setReg8(0, res);
                return;
            }
            case 5: { // op AX, imm16
                ushort imm = c.fetch16();
                ushort res = alu16(c, aluOp, c.regs[REG_AX], imm);
                if (aluOp != 7) c.regs[REG_AX] = res;
                return;
            }
            }
        }
        switch (op) {
        case 0x06: c.push16(c.segs[SEG_ES]); return;
        case 0x07: c.segs[SEG_ES] = c.pop16(); return;
        case 0x0E: c.push16(c.segs[SEG_CS]); return;
        case 0x16: c.push16(c.segs[SEG_SS]); return;
        case 0x17: c.segs[SEG_SS] = c.pop16(); return;
        case 0x1E: c.push16(c.segs[SEG_DS]); return;
        case 0x1F: c.segs[SEG_DS] = c.pop16(); return;
        case 0x27: execDAA(c); return;
        case 0x2F: execDAS(c); return;
        case 0x37: execAAA(c); return;
        case 0x3F: execAAS(c); return;
        default: return;
        }
    }

    // 0x40 .. 0x5F: INC / DEC / PUSH / POP r16
    if (op >= 0x40 && op <= 0x47) {
        uint r = op & 7;
        bool oldCF = c.getFlag(FL_CF);
        c.regs[r] = alu16(c, 0, c.regs[r], 1);
        c.setFlag(FL_CF, oldCF);
        return;
    }
    if (op >= 0x48 && op <= 0x4F) {
        uint r = op & 7;
        bool oldCF = c.getFlag(FL_CF);
        c.regs[r] = alu16(c, 5, c.regs[r], 1);
        c.setFlag(FL_CF, oldCF);
        return;
    }
    if (op >= 0x50 && op <= 0x57) {
        c.push16(c.regs[op & 7]);
        return;
    }
    if (op >= 0x58 && op <= 0x5F) {
        c.regs[op & 7] = c.pop16();
        return;
    }

    // 0x60 .. 0x6F: NEC V30 / 80186 instructions (PUSHA, POPA, PUSH imm, IMUL imm)
    if (op == 0x60) { // PUSHA
        ushort tmpSP = c.regs[REG_SP];
        c.push16(c.regs[REG_AX]);
        c.push16(c.regs[REG_CX]);
        c.push16(c.regs[REG_DX]);
        c.push16(c.regs[REG_BX]);
        c.push16(tmpSP);
        c.push16(c.regs[REG_BP]);
        c.push16(c.regs[REG_SI]);
        c.push16(c.regs[REG_DI]);
        return;
    }
    if (op == 0x61) { // POPA
        c.regs[REG_DI] = c.pop16();
        c.regs[REG_SI] = c.pop16();
        c.regs[REG_BP] = c.pop16();
        cast(void)c.pop16(); // discard SP
        c.regs[REG_BX] = c.pop16();
        c.regs[REG_DX] = c.pop16();
        c.regs[REG_CX] = c.pop16();
        c.regs[REG_AX] = c.pop16();
        return;
    }
    if (op == 0x68) { c.push16(c.fetch16()); return; } // PUSH imm16
    if (op == 0x6A) { c.push16(cast(ushort)cast(short)cast(byte)c.fetch8()); return; } // PUSH imm8
    if (op == 0x69 || op == 0x6B) { // IMUL r16, r/m16, imm16/imm8
        auto m = decodeModRM(c);
        short a = cast(short)readRM16(c, m);
        short b = (op == 0x69) ? cast(short)c.fetch16() : cast(short)cast(byte)c.fetch8();
        int prod = cast(int)a * cast(int)b;
        c.regs[m.reg] = cast(ushort)prod;
        bool ovf = (prod != cast(int)cast(short)prod);
        c.setFlag(FL_CF | FL_OF, ovf);
        return;
    }

    // 0x70 .. 0x7F: Conditional short jumps Jcc rel8
    if (op >= 0x70 && op <= 0x7F) {
        byte rel = cast(byte)c.fetch8();
        if (evalCond(c, op & 0xF)) {
            c.ip = cast(ushort)(c.ip + cast(short)rel);
        }
        return;
    }

    // 0xB0 .. 0xBF: MOV r8/r16, imm
    if (op >= 0xB0 && op <= 0xB7) {
        c.setReg8(op & 7, c.fetch8());
        return;
    }
    if (op >= 0xB8 && op <= 0xBF) {
        c.regs[op & 7] = c.fetch16();
        return;
    }

    switch (op) {
    case 0x80: case 0x82: { // GRP1 r/m8, imm8
        auto m = decodeModRM(c);
        ubyte imm = c.fetch8();
        ubyte res = alu8(c, m.reg, readRM8(c, m), imm);
        if (m.reg != 7) writeRM8(c, m, res);
        return;
    }
    case 0x81: { // GRP1 r/m16, imm16
        auto m = decodeModRM(c);
        ushort imm = c.fetch16();
        ushort res = alu16(c, m.reg, readRM16(c, m), imm);
        if (m.reg != 7) writeRM16(c, m, res);
        return;
    }
    case 0x83: { // GRP1 r/m16, sign-ext imm8
        auto m = decodeModRM(c);
        ushort imm = cast(ushort)cast(short)cast(byte)c.fetch8();
        ushort res = alu16(c, m.reg, readRM16(c, m), imm);
        if (m.reg != 7) writeRM16(c, m, res);
        return;
    }
    case 0x84: { // TEST r/m8, r8
        auto m = decodeModRM(c);
        alu8(c, 4, readRM8(c, m), c.getReg8(m.reg));
        return;
    }
    case 0x85: { // TEST r/m16, r16
        auto m = decodeModRM(c);
        alu16(c, 4, readRM16(c, m), c.regs[m.reg]);
        return;
    }
    case 0x86: { // XCHG r8, r/m8
        auto m = decodeModRM(c);
        ubyte a = c.getReg8(m.reg);
        ubyte b = readRM8(c, m);
        c.setReg8(m.reg, b);
        writeRM8(c, m, a);
        return;
    }
    case 0x87: { // XCHG r16, r/m16
        auto m = decodeModRM(c);
        ushort a = c.regs[m.reg];
        ushort b = readRM16(c, m);
        c.regs[m.reg] = b;
        writeRM16(c, m, a);
        return;
    }
    case 0x88: { auto m = decodeModRM(c); writeRM8(c, m, c.getReg8(m.reg)); return; }
    case 0x89: { auto m = decodeModRM(c); writeRM16(c, m, c.regs[m.reg]); return; }
    case 0x8A: { auto m = decodeModRM(c); c.setReg8(m.reg, readRM8(c, m)); return; }
    case 0x8B: { auto m = decodeModRM(c); c.regs[m.reg] = readRM16(c, m); return; }
    case 0x8C: { auto m = decodeModRM(c); writeRM16(c, m, c.segs[m.reg & 3]); return; }
    case 0x8D: { auto m = decodeModRM(c); c.regs[m.reg] = m.off; return; } // LEA
    case 0x8E: { auto m = decodeModRM(c); c.segs[m.reg & 3] = readRM16(c, m); return; }
    case 0x8F: { auto m = decodeModRM(c); writeRM16(c, m, c.pop16()); return; }

    case 0x90: return; // NOP
    case 0x91: .. case 0x97: {
        uint r = op & 7;
        ushort t = c.regs[REG_AX];
        c.regs[REG_AX] = c.regs[r];
        c.regs[r] = t;
        return;
    }
    case 0x98: // CBW
        c.regs[REG_AX] = cast(ushort)cast(short)cast(byte)c.getReg8(0);
        return;
    case 0x99: // CWD
        c.regs[REG_DX] = (c.regs[REG_AX] & 0x8000) ? 0xFFFF : 0x0000;
        return;
    case 0x9A: { // CALL far ptr16:16
        ushort noff = c.fetch16();
        ushort nseg = c.fetch16();
        c.push16(c.segs[SEG_CS]);
        c.push16(c.ip);
        c.ip = noff;
        c.segs[SEG_CS] = nseg;
        return;
    }
    case 0x9C: c.push16(c.flags); return;
    case 0x9D: c.flags = cast(ushort)((c.pop16() & 0x0FD5) | FL_FIXED); return;
    case 0x9E: c.flags = cast(ushort)((c.flags & 0xFF00) | (c.getReg8(4) & 0xD5) | 2); return;
    case 0x9F: c.setReg8(4, cast(ubyte)(c.flags & 0xFF)); return;

    case 0xA0: { ushort off = c.fetch16(); c.setReg8(0, c.read8(c.effSeg(SEG_DS), off)); return; }
    case 0xA1: { ushort off = c.fetch16(); c.regs[REG_AX] = c.read16(c.effSeg(SEG_DS), off); return; }
    case 0xA2: { ushort off = c.fetch16(); c.write8(c.effSeg(SEG_DS), off, c.getReg8(0)); return; }
    case 0xA3: { ushort off = c.fetch16(); c.write16(c.effSeg(SEG_DS), off, c.regs[REG_AX]); return; }
    case 0xA4: case 0xA5: case 0xA6: case 0xA7:
    case 0xAA: case 0xAB: case 0xAC: case 0xAD:
    case 0xAE: case 0xAF:
        execStringOp(c, op);
        return;
    case 0xA8: { ubyte imm = c.fetch8(); alu8(c, 4, c.getReg8(0), imm); return; }
    case 0xA9: { ushort imm = c.fetch16(); alu16(c, 4, c.regs[REG_AX], imm); return; }

    case 0xC0: { // V30/186 Shift r/m8, imm8
        auto m = decodeModRM(c);
        ubyte cnt = c.fetch8();
        writeRM8(c, m, shift8(c, m.reg, readRM8(c, m), cnt));
        return;
    }
    case 0xC1: { // V30/186 Shift r/m16, imm8
        auto m = decodeModRM(c);
        ubyte cnt = c.fetch8();
        writeRM16(c, m, shift16(c, m.reg, readRM16(c, m), cnt));
        return;
    }
    case 0xC2: { ushort imm = c.fetch16(); c.ip = c.pop16(); c.regs[REG_SP] = cast(ushort)(c.regs[REG_SP] + imm); return; }
    case 0xC3: c.ip = c.pop16(); return;
    case 0xC4: { // LES
        auto m = decodeModRM(c);
        c.regs[m.reg] = c.read16(m.seg, m.off);
        c.segs[SEG_ES] = c.read16(m.seg, cast(ushort)(m.off + 2));
        return;
    }
    case 0xC5: { // LDS
        auto m = decodeModRM(c);
        c.regs[m.reg] = c.read16(m.seg, m.off);
        c.segs[SEG_DS] = c.read16(m.seg, cast(ushort)(m.off + 2));
        return;
    }
    case 0xC6: { auto m = decodeModRM(c); ubyte imm = c.fetch8(); writeRM8(c, m, imm); return; }
    case 0xC7: { auto m = decodeModRM(c); ushort imm = c.fetch16(); writeRM16(c, m, imm); return; }
    case 0xC8: { // V30/186 ENTER imm16, imm8
        ushort alloc = c.fetch16();
        ubyte level = c.fetch8() & 31;
        c.push16(c.regs[REG_BP]);
        ushort framePtr = c.regs[REG_SP];
        if (level > 0) {
            foreach (_; 1 .. level) {
                c.regs[REG_BP] = cast(ushort)(c.regs[REG_BP] - 2);
                c.push16(c.read16(c.segs[SEG_SS], c.regs[REG_BP]));
            }
            c.push16(framePtr);
        }
        c.regs[REG_BP] = framePtr;
        c.regs[REG_SP] = cast(ushort)(c.regs[REG_SP] - alloc);
        return;
    }
    case 0xC9: // V30/186 LEAVE
        c.regs[REG_SP] = c.regs[REG_BP];
        c.regs[REG_BP] = c.pop16();
        return;
    case 0xCA: { ushort imm = c.fetch16(); c.ip = c.pop16(); c.segs[SEG_CS] = c.pop16(); c.regs[REG_SP] = cast(ushort)(c.regs[REG_SP] + imm); return; }
    case 0xCB: c.ip = c.pop16(); c.segs[SEG_CS] = c.pop16(); return;
    case 0xCC: c.doInt(3); return;
    case 0xCD: c.doInt(c.fetch8()); return;
    case 0xCE: if (c.getFlag(FL_OF)) c.doInt(4); return;
    case 0xCF: // IRET
        c.ip = c.pop16();
        c.segs[SEG_CS] = c.pop16();
        c.flags = cast(ushort)((c.pop16() & 0x0FD5) | FL_FIXED);
        return;

    case 0xD0: { auto m = decodeModRM(c); writeRM8(c, m, shift8(c, m.reg, readRM8(c, m), 1)); return; }
    case 0xD1: { auto m = decodeModRM(c); writeRM16(c, m, shift16(c, m.reg, readRM16(c, m), 1)); return; }
    case 0xD2: { auto m = decodeModRM(c); writeRM8(c, m, shift8(c, m.reg, readRM8(c, m), c.getReg8(1))); return; }
    case 0xD3: { auto m = decodeModRM(c); writeRM16(c, m, shift16(c, m.reg, readRM16(c, m), c.getReg8(1))); return; }
    case 0xD4: execAAM(c, c.fetch8()); return;
    case 0xD5: execAAD(c, c.fetch8()); return;
    case 0xD7: { // XLATB (respects segment override!)
        ushort off = cast(ushort)(c.regs[REG_BX] + c.getReg8(0));
        c.setReg8(0, c.read8(c.effSeg(SEG_DS), off));
        return;
    }

    case 0xE0: { // LOOPNZ
        byte rel = cast(byte)c.fetch8();
        c.regs[REG_CX] = cast(ushort)(c.regs[REG_CX] - 1);
        if (c.regs[REG_CX] != 0 && !c.getFlag(FL_ZF)) c.ip = cast(ushort)(c.ip + cast(short)rel);
        return;
    }
    case 0xE1: { // LOOPZ
        byte rel = cast(byte)c.fetch8();
        c.regs[REG_CX] = cast(ushort)(c.regs[REG_CX] - 1);
        if (c.regs[REG_CX] != 0 && c.getFlag(FL_ZF)) c.ip = cast(ushort)(c.ip + cast(short)rel);
        return;
    }
    case 0xE2: { // LOOP
        byte rel = cast(byte)c.fetch8();
        c.regs[REG_CX] = cast(ushort)(c.regs[REG_CX] - 1);
        if (c.regs[REG_CX] != 0) c.ip = cast(ushort)(c.ip + cast(short)rel);
        return;
    }
    case 0xE3: { // JCXZ
        byte rel = cast(byte)c.fetch8();
        if (c.regs[REG_CX] == 0) c.ip = cast(ushort)(c.ip + cast(short)rel);
        return;
    }
    case 0xE8: { // CALL rel16
        short rel = cast(short)c.fetch16();
        c.push16(c.ip);
        c.ip = cast(ushort)(c.ip + rel);
        return;
    }
    case 0xE9: { short rel = cast(short)c.fetch16(); c.ip = cast(ushort)(c.ip + rel); return; }
    case 0xEA: { ushort noff = c.fetch16(); ushort nseg = c.fetch16(); c.ip = noff; c.segs[SEG_CS] = nseg; return; }
    case 0xEB: { byte rel = cast(byte)c.fetch8(); c.ip = cast(ushort)(c.ip + cast(short)rel); return; }

    case 0xF4: c.halted = true; return; // HLT
    case 0xF5: c.flags ^= FL_CF; return; // CMC
    case 0xF6: { // GRP3 r/m8
        auto m = decodeModRM(c);
        ubyte v = readRM8(c, m);
        final switch (m.reg) {
        case 0: case 1: alu8(c, 4, v, c.fetch8()); break;
        case 2: writeRM8(c, m, cast(ubyte)~v); break;
        case 3: writeRM8(c, m, alu8(c, 5, 0, v)); c.setFlag(FL_CF, v != 0); break;
        case 4: { // MUL r/m8
            ushort prod = cast(ushort)(cast(ushort)c.getReg8(0) * cast(ushort)v);
            c.regs[REG_AX] = prod;
            c.setFlag(FL_CF | FL_OF, (prod >> 8) != 0);
            break;
        }
        case 5: { // IMUL r/m8
            short prod = cast(short)(cast(short)cast(byte)c.getReg8(0) * cast(short)cast(byte)v);
            c.regs[REG_AX] = cast(ushort)prod;
            c.setFlag(FL_CF | FL_OF, prod != cast(short)cast(byte)prod);
            break;
        }
        case 6: { // DIV r/m8
            if (v == 0) { c.doInt(0); return; }
            uint q = c.regs[REG_AX] / v;
            uint r = c.regs[REG_AX] % v;
            if (q > 0xFF) { c.doInt(0); return; }
            c.setReg8(0, cast(ubyte)q);
            c.setReg8(4, cast(ubyte)r);
            break;
        }
        case 7: { // IDIV r/m8
            byte sv = cast(byte)v;
            if (sv == 0) { c.doInt(0); return; }
            int q = cast(short)c.regs[REG_AX] / sv;
            int r = cast(short)c.regs[REG_AX] % sv;
            if (q < -128 || q > 127) { c.doInt(0); return; }
            c.setReg8(0, cast(ubyte)cast(byte)q);
            c.setReg8(4, cast(ubyte)cast(byte)r);
            break;
        }
        }
        return;
    }
    case 0xF7: { // GRP3 r/m16
        auto m = decodeModRM(c);
        ushort v = readRM16(c, m);
        final switch (m.reg) {
        case 0: case 1: alu16(c, 4, v, c.fetch16()); break;
        case 2: writeRM16(c, m, cast(ushort)~v); break;
        case 3: writeRM16(c, m, alu16(c, 5, 0, v)); c.setFlag(FL_CF, v != 0); break;
        case 4: { // MUL r/m16
            uint prod = cast(uint)c.regs[REG_AX] * cast(uint)v;
            c.regs[REG_AX] = cast(ushort)prod;
            c.regs[REG_DX] = cast(ushort)(prod >> 16);
            c.setFlag(FL_CF | FL_OF, c.regs[REG_DX] != 0);
            break;
        }
        case 5: { // IMUL r/m16
            int prod = cast(int)cast(short)c.regs[REG_AX] * cast(int)cast(short)v;
            c.regs[REG_AX] = cast(ushort)prod;
            c.regs[REG_DX] = cast(ushort)(prod >> 16);
            c.setFlag(FL_CF | FL_OF, prod != cast(int)cast(short)prod);
            break;
        }
        case 6: { // DIV r/m16
            if (v == 0) { c.doInt(0); return; }
            uint num = (cast(uint)c.regs[REG_DX] << 16) | c.regs[REG_AX];
            uint q = num / v;
            uint r = num % v;
            if (q > 0xFFFF) { c.doInt(0); return; }
            c.regs[REG_AX] = cast(ushort)q;
            c.regs[REG_DX] = cast(ushort)r;
            break;
        }
        case 7: { // IDIV r/m16
            short sv = cast(short)v;
            if (sv == 0) { c.doInt(0); return; }
            int num = cast(int)((cast(uint)c.regs[REG_DX] << 16) | c.regs[REG_AX]);
            int q = num / sv;
            int r = num % sv;
            if (q < -32768 || q > 32767) { c.doInt(0); return; }
            c.regs[REG_AX] = cast(ushort)cast(short)q;
            c.regs[REG_DX] = cast(ushort)cast(short)r;
            break;
        }
        }
        return;
    }
    case 0xF8: c.setFlag(FL_CF, false); return; // CLC
    case 0xF9: c.setFlag(FL_CF, true); return;  // STC
    case 0xFA: c.setFlag(FL_IF, false); return; // CLI
    case 0xFB: c.setFlag(FL_IF, true); return;  // STI
    case 0xFC: c.setFlag(FL_DF, false); return; // CLD
    case 0xFD: c.setFlag(FL_DF, true); return;  // STD
    case 0xFE: { // GRP4 INC/DEC r/m8
        auto m = decodeModRM(c);
        bool oldCF = c.getFlag(FL_CF);
        ubyte v = readRM8(c, m);
        if (m.reg == 0) writeRM8(c, m, alu8(c, 0, v, 1));
        else if (m.reg == 1) writeRM8(c, m, alu8(c, 5, v, 1));
        c.setFlag(FL_CF, oldCF);
        return;
    }
    case 0xFF: { // GRP5 INC/DEC/CALL/JMP/PUSH r/m16
        auto m = decodeModRM(c);
        ushort v = readRM16(c, m);
        switch (m.reg) {
        case 0: { bool cf = c.getFlag(FL_CF); writeRM16(c, m, alu16(c, 0, v, 1)); c.setFlag(FL_CF, cf); break; }
        case 1: { bool cf = c.getFlag(FL_CF); writeRM16(c, m, alu16(c, 5, v, 1)); c.setFlag(FL_CF, cf); break; }
        case 2: c.push16(c.ip); c.ip = v; break;
        case 4: c.ip = v; break;
        case 6: c.push16(v); break;
        default: break;
        }
        return;
    }
    default:
        return;
    }
}
