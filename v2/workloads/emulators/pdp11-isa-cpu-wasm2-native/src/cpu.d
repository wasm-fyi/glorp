module cpu;

@nogc nothrow:

extern (C) void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) {
        d[i] = v;
    }
    return dst;
}

extern (C) void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

enum ushort IO_TTY_OUT = 0xFF76;

enum ushort PSW_C = 0x0001;
enum ushort PSW_V = 0x0002;
enum ushort PSW_Z = 0x0004;
enum ushort PSW_N = 0x0008;
enum ushort PSW_T = 0x0010;

struct Pdp11Cpu {
@nogc nothrow:
    ubyte[65536] ram;
    ushort[8] r; // R0..R5, R6=SP, R7=PC
    ushort psw;
    ulong cycles;
    uint instrs;
    bool halted;
    ubyte[256] out_buf;
    uint out_len;

    void reset() {
        for (uint i = 0; i < 65536; i++) {
            ram[i] = 0;
        }
        for (int i = 0; i < 8; i++) {
            r[i] = 0;
        }
        psw = 0;
        cycles = 0;
        instrs = 0;
        halted = false;
        out_len = 0;
    }

    ubyte read8(ushort addr) {
        cycles += 1;
        return ram[addr];
    }

    void write8(ushort addr, ubyte val) {
        cycles += 1;
        if (addr == IO_TTY_OUT) {
            if (out_len < 256) {
                out_buf[out_len++] = val;
            }
            return;
        }
        ram[addr] = val;
    }

    ushort read16(ushort addr) {
        ushort a = cast(ushort)(addr & 0xFFFE);
        ushort lo = read8(a);
        ushort hi = read8(cast(ushort)(a + 1));
        return cast(ushort)(lo | (hi << 8));
    }

    void write16(ushort addr, ushort val) {
        ushort a = cast(ushort)(addr & 0xFFFE);
        write8(a, cast(ubyte)(val & 0xFF));
        write8(cast(ushort)(a + 1), cast(ubyte)(val >> 8));
    }

    ushort fetch16() {
        ushort v = read16(r[7]);
        r[7] = cast(ushort)(r[7] + 2);
        return v;
    }

    void push16(ushort val) {
        r[6] = cast(ushort)(r[6] - 2);
        write16(r[6], val);
    }

    ushort pop16() {
        ushort v = read16(r[6]);
        r[6] = cast(ushort)(r[6] + 2);
        return v;
    }

    void setFlag(ushort mask, bool on) {
        if (on) psw |= mask;
        else psw &= cast(ushort)~mask;
    }

    void setNZ16(ushort v) {
        setFlag(PSW_Z, v == 0);
        setFlag(PSW_N, (v & 0x8000) != 0);
    }

    void setNZ8(ubyte v) {
        setFlag(PSW_Z, v == 0);
        setFlag(PSW_N, (v & 0x80) != 0);
    }
}
