module math_det;

@nogc nothrow:

extern(C) void* memset(void* dst, int val, size_t n) @trusted {
    ubyte* p = cast(ubyte*)dst;
    ubyte b = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) {
        p[i] = b;
    }
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) @trusted {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

extern(C) void* memmove(void* dst, const(void)* src, size_t n) @trusted {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

pragma(LDC_intrinsic, "llvm.sqrt.f64")
double detSqrt(double x) pure @safe;

pragma(LDC_intrinsic, "llvm.fabs.f64")
double detFabs(double x) pure @safe;

ulong splitmix64(ref ulong state) pure @safe {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

ulong fnvMixU64(ulong h, ulong v) pure @safe {
    h ^= v;
    h *= 0x100000001b3UL;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccdUL;
    h ^= h >> 33;
    return h;
}

ulong fnvMixF64(ulong h, double x) pure @safe {
    double scaled = x * 1e7;
    long q = cast(long)(scaled + (scaled >= 0.0 ? 0.5 : -0.5));
    return fnvMixU64(h, cast(ulong)q);
}
