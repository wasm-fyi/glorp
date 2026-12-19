module main;

import suite;

extern(C) @nogc nothrow:

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memmove(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

ulong benchmark() {
    ulong h = 14695981039346656037UL;
    if (!verify_kat_laplacian(&h)) {
        return 0xDEAD1001UL;
    }
    if (!verify_kat_generalized_fem(&h)) {
        return 0xDEAD1002UL;
    }
    if (!run_spectral_sweeps(&h)) {
        return 0xDEAD1003UL;
    }
    return h;
}
