module bitset256;

import core.simd;
import ldc.intrinsics;

@nogc nothrow:

/// 256-bit vertex set backed by two SIMD128 ulong2 registers.
struct Bitset256 {
    @nogc nothrow:
    ulong2 lo; // vertices 0..127
    ulong2 hi; // vertices 128..255

    pragma(inline, true)
    static Bitset256 empty() {
        Bitset256 b;
        b.lo = [0UL, 0UL];
        b.hi = [0UL, 0UL];
        return b;
    }

    pragma(inline, true)
    void setBit(int idx) {
        int word = idx >> 6;
        ulong mask = 1UL << (idx & 63);
        if (word == 0) lo[0] |= mask;
        else if (word == 1) lo[1] |= mask;
        else if (word == 2) hi[0] |= mask;
        else hi[1] |= mask;
    }

    pragma(inline, true)
    void clearBit(int idx) {
        int word = idx >> 6;
        ulong mask = ~(1UL << (idx & 63));
        if (word == 0) lo[0] &= mask;
        else if (word == 1) lo[1] &= mask;
        else if (word == 2) hi[0] &= mask;
        else hi[1] &= mask;
    }

    pragma(inline, true)
    bool testBit(int idx) const {
        int word = idx >> 6;
        ulong mask = 1UL << (idx & 63);
        if (word == 0) return (lo[0] & mask) != 0;
        if (word == 1) return (lo[1] & mask) != 0;
        if (word == 2) return (hi[0] & mask) != 0;
        return (hi[1] & mask) != 0;
    }

    pragma(inline, true)
    Bitset256 opAnd(const ref Bitset256 other) const {
        Bitset256 r;
        r.lo = lo & other.lo;
        r.hi = hi & other.hi;
        return r;
    }

    pragma(inline, true)
    Bitset256 opOr(const ref Bitset256 other) const {
        Bitset256 r;
        r.lo = lo | other.lo;
        r.hi = hi | other.hi;
        return r;
    }

    pragma(inline, true)
    Bitset256 opAndNot(const ref Bitset256 other) const {
        Bitset256 r;
        r.lo = lo & ~other.lo;
        r.hi = hi & ~other.hi;
        return r;
    }

    pragma(inline, true)
    bool isEmpty() const {
        ulong2 comb = lo | hi;
        return (comb[0] | comb[1]) == 0UL;
    }

    pragma(inline, true)
    int popcount() const {
        return cast(int)(
            llvm_ctpop(lo[0]) + llvm_ctpop(lo[1]) +
            llvm_ctpop(hi[0]) + llvm_ctpop(hi[1])
        );
    }

    pragma(inline, true)
    int intersectPopcount(const ref Bitset256 other) const {
        ulong2 a = lo & other.lo;
        ulong2 b = hi & other.hi;
        return cast(int)(
            llvm_ctpop(a[0]) + llvm_ctpop(a[1]) +
            llvm_ctpop(b[0]) + llvm_ctpop(b[1])
        );
    }

    pragma(inline, true)
    ulong hashWords(ulong h) const {
        ulong[4] w = [lo[0], lo[1], hi[0], hi[1]];
        foreach (x; w) {
            h ^= x;
            h *= 1099511628211UL;
        }
        return h;
    }
}

pragma(inline, true)
int ctz64(ulong x) {
    return cast(int)llvm_cttz(x, true);
}
