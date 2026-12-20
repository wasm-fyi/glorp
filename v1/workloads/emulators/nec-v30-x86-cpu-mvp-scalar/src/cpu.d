module cpu;

// 16-bit general-purpose register indices (standard x86 encoding order)
enum : uint {
    REG_AX = 0,
    REG_CX = 1,
    REG_DX = 2,
    REG_BX = 3,
    REG_SP = 4,
    REG_BP = 5,
    REG_SI = 6,
    REG_DI = 7,
}

// Segment register indices (standard x86 encoding order)
enum : uint {
    SEG_ES = 0,
    SEG_CS = 1,
    SEG_SS = 2,
    SEG_DS = 3,
    SEG_NONE = 4,
}

// REP prefix modes
enum : uint {
    REP_NONE = 0,
    REP_NZ   = 1, // 0xF2 REPNE/REPNZ
    REP_Z    = 2, // 0xF3 REP/REPE/REPZ
}

// x86 FLAGS bit masks
enum : ushort {
    FL_CF = 0x0001,
    FL_PF = 0x0004,
    FL_AF = 0x0010,
    FL_ZF = 0x0040,
    FL_SF = 0x0080,
    FL_TF = 0x0100,
    FL_IF = 0x0200,
    FL_DF = 0x0400,
    FL_OF = 0x0800,
    FL_FIXED = 0xF002,
}

enum uint RAM_SIZE = 1024 * 1024; // Full 1MB 8086 / NEC V30 real-mode address space (20-bit)

// Even-parity lookup table for low 8 bits
static immutable ubyte[256] PARITY_LUT = [
    1,0,0,1,0,1,1,0,0,1,1,0,1,0,0,1, 0,1,1,0,1,0,0,1,1,0,0,1,0,1,1,0,
    0,1,1,0,1,0,0,1,1,0,0,1,0,1,1,0, 1,0,0,1,0,1,1,0,0,1,1,0,1,0,0,1,
    0,1,1,0,1,0,0,1,1,0,0,1,0,1,1,0, 1,0,0,1,0,1,1,0,0,1,1,0,1,0,0,1,
    1,0,0,1,0,1,1,0,0,1,1,0,1,0,0,1, 0,1,1,0,1,0,0,1,1,0,0,1,0,1,1,0,
    0,1,1,0,1,0,0,1,1,0,0,1,0,1,1,0, 1,0,0,1,0,1,1,0,0,1,1,0,1,0,0,1,
    1,0,0,1,0,1,1,0,0,1,1,0,1,0,0,1, 0,1,1,0,1,0,0,1,1,0,0,1,0,1,1,0,
    1,0,0,1,0,1,1,0,0,1,1,0,1,0,0,1, 0,1,1,0,1,0,0,1,1,0,0,1,0,1,1,0,
    0,1,1,0,1,0,0,1,1,0,0,1,0,1,1,0, 1,0,0,1,0,1,1,0,0,1,1,0,1,0,0,1,
];

struct V30CPU {
    ushort[8] regs;
    ushort[4] segs;
    ushort ip;
    ushort flags;

    // Active instruction prefix state
    uint segOverride;
    uint repMode;

    // Telemetry counters
    ulong insnCount;
    uint repOpsCount;
    uint bcdOpsCount;
    uint segOvCount;
    uint intCount;
    bool halted;

    // 1MB Real-Mode Physical RAM
    ubyte[RAM_SIZE] ram;

    void reset() nothrow @nogc {
        foreach (i; 0 .. 8) regs[i] = 0;
        foreach (i; 0 .. 4) segs[i] = 0;
        ip = 0;
        flags = FL_FIXED | FL_IF;
        segOverride = SEG_NONE;
        repMode = REP_NONE;
        insnCount = 0;
        repOpsCount = 0;
        bcdOpsCount = 0;
        segOvCount = 0;
        intCount = 0;
        halted = false;
        // Clear active 256KB window + IVT cleanly (bulk-memory memory.fill!)
        ram[0 .. 0x40000] = 0;
    }

    pragma(inline, true)
    uint physAddr(ushort seg, ushort off) const nothrow @nogc {
        return ((cast(uint)seg << 4) + cast(uint)off) & 0xFFFFFu;
    }

    pragma(inline, true)
    ubyte read8(ushort seg, ushort off) const nothrow @nogc {
        return ram[physAddr(seg, off)];
    }

    pragma(inline, true)
    ushort read16(ushort seg, ushort off) const nothrow @nogc {
        uint lo = ram[physAddr(seg, off)];
        uint hi = ram[physAddr(seg, cast(ushort)(off + 1))];
        return cast(ushort)(lo | (hi << 8));
    }

    pragma(inline, true)
    void write8(ushort seg, ushort off, ubyte val) nothrow @nogc {
        ram[physAddr(seg, off)] = val;
    }

    pragma(inline, true)
    void write16(ushort seg, ushort off, ushort val) nothrow @nogc {
        ram[physAddr(seg, off)] = cast(ubyte)(val & 0xFF);
        ram[physAddr(seg, cast(ushort)(off + 1))] = cast(ubyte)(val >> 8);
    }

    pragma(inline, true)
    ubyte fetch8() nothrow @nogc {
        ubyte v = read8(segs[SEG_CS], ip);
        ip = cast(ushort)(ip + 1);
        return v;
    }

    pragma(inline, true)
    ushort fetch16() nothrow @nogc {
        ushort v = read16(segs[SEG_CS], ip);
        ip = cast(ushort)(ip + 2);
        return v;
    }

    pragma(inline, true)
    ubyte getReg8(uint idx) const nothrow @nogc {
        uint r = idx & 3;
        if (idx & 4) return cast(ubyte)(regs[r] >> 8);
        return cast(ubyte)(regs[r] & 0xFF);
    }

    pragma(inline, true)
    void setReg8(uint idx, ubyte val) nothrow @nogc {
        uint r = idx & 3;
        if (idx & 4) {
            regs[r] = cast(ushort)((regs[r] & 0x00FF) | (cast(ushort)val << 8));
        } else {
            regs[r] = cast(ushort)((regs[r] & 0xFF00) | val);
        }
    }

    pragma(inline, true)
    ushort effSeg(uint defaultSeg) const nothrow @nogc {
        if (segOverride != SEG_NONE) return segs[segOverride];
        return segs[defaultSeg];
    }

    pragma(inline, true)
    void push16(ushort val) nothrow @nogc {
        regs[REG_SP] = cast(ushort)(regs[REG_SP] - 2);
        write16(segs[SEG_SS], regs[REG_SP], val);
    }

    pragma(inline, true)
    ushort pop16() nothrow @nogc {
        ushort v = read16(segs[SEG_SS], regs[REG_SP]);
        regs[REG_SP] = cast(ushort)(regs[REG_SP] + 2);
        return v;
    }

    void setFlag(ushort mask, bool on) nothrow @nogc {
        if (on) flags |= mask;
        else flags &= cast(ushort)~mask;
    }

    bool getFlag(ushort mask) const nothrow @nogc {
        return (flags & mask) != 0;
    }

    void setSZP8(ubyte v) nothrow @nogc {
        flags &= cast(ushort)~(FL_SF | FL_ZF | FL_PF);
        if (v == 0) flags |= FL_ZF;
        if (v & 0x80) flags |= FL_SF;
        if (PARITY_LUT[v]) flags |= FL_PF;
    }

    void setSZP16(ushort v) nothrow @nogc {
        flags &= cast(ushort)~(FL_SF | FL_ZF | FL_PF);
        if (v == 0) flags |= FL_ZF;
        if (v & 0x8000) flags |= FL_SF;
        if (PARITY_LUT[v & 0xFF]) flags |= FL_PF;
    }

    void doInt(ubyte vec) nothrow @nogc {
        intCount++;
        push16(flags);
        push16(segs[SEG_CS]);
        push16(ip);
        flags &= cast(ushort)~(FL_IF | FL_TF);
        ushort off = cast(ushort)(vec * 4);
        ip = read16(0, off);
        segs[SEG_CS] = read16(0, cast(ushort)(off + 2));
    }
}
