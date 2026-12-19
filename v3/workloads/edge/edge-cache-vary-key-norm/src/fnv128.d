module fnv128;

@nogc nothrow:

struct Fnv128 {
    @nogc nothrow:
    ulong hi = 0x6c62272e07bb0142UL;
    ulong lo = 0x62b821756295c58dUL;

    void reset() {
        hi = 0x6c62272e07bb0142UL;
        lo = 0x62b821756295c58dUL;
    }

    pragma(inline, true)
    void updateByte(ubyte b) {
        lo ^= cast(ulong)b;
        // Multiply (hi, lo) by FNV-1a 128-bit prime (2^88 + 0x13B) mod 2^128
        ulong lo0 = lo & 0xFFFF_FFFFUL;
        ulong lo1 = lo >> 32;
        ulong p0 = lo0 * 0x13BUL;
        ulong p1 = lo1 * 0x13BUL + (p0 >> 32);
        ulong newLo = (p0 & 0xFFFF_FFFFUL) | (p1 << 32);
        ulong carry = p1 >> 32;
        ulong newHi = (lo << 24) + hi * 0x13BUL + carry;
        lo = newLo;
        hi = newHi;
    }

    void update(const(ubyte)[] data) {
        foreach (b; data) {
            updateByte(b);
        }
    }

    void updateSep(ubyte sep) {
        updateByte(sep);
    }
}
