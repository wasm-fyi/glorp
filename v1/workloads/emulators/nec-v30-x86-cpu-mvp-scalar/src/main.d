module main;

import cpu;
import exec;
import programs;

alias int4 = __vector(int[4]);

private __gshared V30CPU g_v30;

pragma(inline, true)
private ulong mix64(ulong h, ulong v) nothrow @nogc {
    h ^= v;
    h *= 0x100000001B3UL;
    return h;
}

// Wasm SIMD128 4-lane vector fold over real-mode segment memory
private ulong simdSegmentDigest(const ubyte* ptr, uint len, uint seed) nothrow @nogc {
    int4 acc0 = [cast(int)0x9E3779B9u, cast(int)0x85EBCA6Bu, cast(int)0xC2B2AE35u, cast(int)0x27D4EB2Fu];
    int4 acc1 = [cast(int)0x165667B1u, cast(int)0x243F6A88u, cast(int)0x85A308D3u, cast(int)0x13198A2Eu];
    acc0 = acc0 ^ cast(int)seed;
    acc1 = acc1 + cast(int)seed;
    immutable int4 mult = [0x01000193, 0x1B873593, 0x2C1B3C6D, 0x297A2D39];

    uint nVec = len / 16;
    const(int4)* vptr = cast(const(int4)*)ptr;
    foreach (i; 0 .. nVec) {
        int4 v = vptr[i];
        int4 x = acc0 ^ v;
        acc0 = (x * mult) + (acc1 >> 7);
        acc1 = (acc1 << 5) ^ acc0;
    }

    uint l0 = cast(uint)acc0.array[0] ^ cast(uint)acc1.array[3];
    uint l1 = cast(uint)acc0.array[1] ^ cast(uint)acc1.array[2];
    uint l2 = cast(uint)acc0.array[2] ^ cast(uint)acc1.array[1];
    uint l3 = cast(uint)acc0.array[3] ^ cast(uint)acc1.array[0];

    ulong hi = (cast(ulong)l0 << 32) | cast(ulong)l1;
    ulong lo = (cast(ulong)l2 << 32) | cast(ulong)l3;
    return hi ^ (lo * 0x9E3779B97F4A7C15UL);
}

extern(C) ulong benchmark() nothrow @nogc {
    ulong total = 0xCBF29CE484222325UL;
    immutable uint[2] seeds = [0x8086BEEFu, 0x30C0FFEEu];

    foreach (run; 0 .. 2) {
        g_v30.reset();
        loadV30Program(g_v30, seeds[run]);

        foreach (step; 0 .. 600000) {
            v30Step(g_v30);
            if (g_v30.halted) break;
        }

        // Fold architectural state: 8 general regs + 4 segment regs + IP/FLAGS + telemetry
        foreach (i; 0 .. 8) {
            total = mix64(total, g_v30.regs[i]);
        }
        foreach (i; 0 .. 4) {
            total = mix64(total, g_v30.segs[i]);
        }
        total = mix64(total, (cast(ulong)g_v30.ip << 16) | g_v30.flags);
        total = mix64(total, g_v30.insnCount);
        total = mix64(total, (cast(ulong)g_v30.repOpsCount << 32) | g_v30.bcdOpsCount);
        total = mix64(total, (cast(ulong)g_v30.segOvCount << 32) | g_v30.intCount);
        total = mix64(total, g_v30.halted ? 1 : 0);

        // SIMD128 digests of DS (0x10000..0x13100) and ES (0x20000..0x23400) segments
        total = mix64(total, simdSegmentDigest(&g_v30.ram[0x10000], 0x3100, seeds[run]));
        total = mix64(total, simdSegmentDigest(&g_v30.ram[0x20000], 0x3400, seeds[run] ^ 0xA5A5u));
    }

    return total;
}
