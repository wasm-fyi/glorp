module main;

import machine;
import programs;

@nogc nothrow:

extern(C) void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*) dst;
    ubyte v = cast(ubyte) c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*) dst;
    const(ubyte)* s = cast(const(ubyte)*) src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

private ulong fnv64(ulong h, ulong v) {
    for (int i = 0; i < 8; i++) {
        h ^= (v & 0xff);
        h *= 1099511628211UL;
        v >>= 8;
    }
    return h;
}

private __gshared PCodeVM gVm;

extern(C) ulong benchmark() {
    ulong checksum = 14695981039346656037UL;

    for (int seed = 0; seed < 8; seed++) {
        ulong h1 = runNestedQuickSort(gVm, seed);
        if (h1 == 0UL) return 0xDEAD0001UL | cast(ulong) seed;
        checksum = fnv64(checksum, h1);
    }

    ulong h2 = runAckAndMcCarthy(gVm);
    if (h2 == 0UL) return 0xDEAD0002UL;
    checksum = fnv64(checksum, h2);

    ulong h3 = runNestedSieve(gVm);
    if (h3 == 0UL) return 0xDEAD0003UL;
    checksum = fnv64(checksum, h3);

    return checksum;
}
