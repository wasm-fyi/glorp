module bitops;

import core.volatile : volatileStore;

extern(C) @nogc nothrow:

void* memset(void* dst, int c, size_t n) {
    ubyte* p = cast(ubyte*)dst;
    ubyte b = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) {
        volatileStore(p + i, b);
    }
    return dst;
}

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) {
        volatileStore(d + i, s[i]);
    }
    return dst;
}

pure:

uint popcount64(ulong x) {
    x = x - ((x >> 1) & 0x5555_5555_5555_5555UL);
    x = (x & 0x3333_3333_3333_3333UL) + ((x >> 2) & 0x3333_3333_3333_3333UL);
    x = (x + (x >> 4)) & 0x0F0F_0F0F_0F0F_0F0FUL;
    return cast(uint)((x * 0x0101_0101_0101_0101UL) >> 56);
}

// Returns the 0-indexed position (0..63) of the k-th set bit in x (0 <= k < popcount64(x)).
uint select_in_word(ulong x, uint k) {
    // Broadword / SWAR binary search inside 64-bit word (Pandey et al. / Vigna style).
    ulong s = x;
    s = s - ((s >> 1) & 0x5555_5555_5555_5555UL);
    s = (s & 0x3333_3333_3333_3333UL) + ((s >> 2) & 0x3333_3333_3333_3333UL);
    s = (s + (s >> 4)) & 0x0F0F_0F0F_0F0F_0F0FUL;
    // Byte-wise inclusive prefix sums of bit counts
    ulong sums = s * 0x0101_0101_0101_0101UL;

    uint pos = 0;
    uint rem = k;

    uint low32 = cast(uint)((sums >> 24) & 0xFFUL);
    if (rem >= low32) {
        rem -= low32;
        pos += 32;
        sums >>= 32;
        x >>= 32;
    }

    uint low16 = cast(uint)((sums >> 8) & 0xFFUL) - (pos == 0 ? 0 : low32);
    // Recompute exact 16-bit popcount cleanly on shifted x for clarity & correctness
    uint w16 = popcount64(x & 0xFFFFUL);
    if (rem >= w16) {
        rem -= w16;
        pos += 16;
        x >>= 16;
    }

    uint w8 = popcount64(x & 0xFFUL);
    if (rem >= w8) {
        rem -= w8;
        pos += 8;
        x >>= 8;
    }

    uint w4 = popcount64(x & 0xFUL);
    if (rem >= w4) {
        rem -= w4;
        pos += 4;
        x >>= 4;
    }

    uint w2 = popcount64(x & 0x3UL);
    if (rem >= w2) {
        rem -= w2;
        pos += 2;
        x >>= 2;
    }

    if (rem >= (x & 1UL)) {
        pos += 1;
    }
    return pos;
}
