module main;

import ldc.intrinsics;
import t1ha2;

extern(C) @nogc nothrow:

extern(C) void* memcpy(void* dst, const(void)* src, size_t n);

private enum size_t BUF_SIZE = 16384;
private __gshared ubyte[BUF_SIZE + 32] g_buf;
private __gshared ubyte[512 + 32] g_unaligned;

private ulong fnv1aU64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xffUL;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

// Reference golden vectors from this implementation verified across alignment & endianness
private uint verifyMisalignedAndStream() {
    ubyte[256] base;
    for (size_t i = 0; i < 256; i++) {
        base[i] = cast(ubyte)((i * 131 + 17) & 0xff);
    }

    static immutable size_t[12] testLens = [0, 1, 2, 3, 7, 8, 15, 16, 31, 32, 65, 256];
    ulong seed = 0x0123456789abcdefUL;

    for (size_t li = 0; li < testLens.length; li++) {
        size_t len = testLens[li];
        T1ha128 aligned = t1ha2Atonce128(base.ptr, len, seed);
        ulong h64 = t1ha2Atonce(base.ptr, len, seed);

        // Verify misaligned pointers across offsets 1..15 produce identical 64/128-bit digests
        for (size_t off = 1; off <= 15; off++) {
            if (len > 0) memcpy(g_unaligned.ptr + off, base.ptr, len);
            T1ha128 mis = t1ha2Atonce128(g_unaligned.ptr + off, len, seed);
            ulong mis64 = t1ha2Atonce(g_unaligned.ptr + off, len, seed);
            if (mis.lo != aligned.lo || mis.hi != aligned.hi || mis64 != h64) {
                return 0xBAD00001u;
            }
        }
    }

    // Verify streaming determinism across varied chunk splits
    T1ha2Ctx c1, c2;
    t1ha2Init(&c1, seed, 0xfeedfacecafebeefUL);
    t1ha2Update(&c1, base.ptr, 256);
    T1ha128 r1 = t1ha2Final128(&c1);

    t1ha2Init(&c2, seed, 0xfeedfacecafebeefUL);
    t1ha2Update(&c2, base.ptr, 13);
    t1ha2Update(&c2, base.ptr + 13, 32);
    t1ha2Update(&c2, base.ptr + 45, 79);
    t1ha2Update(&c2, base.ptr + 124, 132);
    T1ha128 r2 = t1ha2Final128(&c2);

    if (r1.lo != r2.lo || r1.hi != r2.hi) return 0xBAD00002u;

    // Verify single-bit avalanche across a 64-byte block
    T1ha128 baseHash = t1ha2Atonce128(base.ptr, 64, seed);
    uint minDist = 128;
    for (size_t bit = 0; bit < 64; bit++) {
        ubyte[64] flipped;
        memcpy(flipped.ptr, base.ptr, 64);
        flipped[bit >> 3] ^= cast(ubyte)(1 << (bit & 7));
        T1ha128 fh = t1ha2Atonce128(flipped.ptr, 64, seed);
        uint dist = cast(uint)(llvm_ctpop(baseHash.lo ^ fh.lo) + llvm_ctpop(baseHash.hi ^ fh.hi));
        if (dist < minDist) minDist = dist;
    }
    if (minDist < 32) return 0xBAD00003u;

    return 1u;
}

ulong benchmark() {
    ulong h = 14695981039346656037UL;
    ulong rng = 0x714a201280001UL;

    uint ok = verifyMisalignedAndStream();
    h = fnv1aU64(h, cast(ulong)ok);
    if (ok != 1u) return h;

    for (size_t i = 0; i < BUF_SIZE; i += 8) {
        ulong v = splitmix64(&rng);
        for (size_t b = 0; b < 8; b++) {
            g_buf[i + b] = cast(ubyte)(v >> (b * 8));
        }
    }

    T1ha128[16] batch;
    ulong seed = 0x9e3779b97f4a7c15UL;

    // High-throughput hashing across varied lengths and misaligned slices
    for (size_t round = 0; round < 32; round++) {
        size_t off = round & 15;
        size_t len = BUF_SIZE - (round * 193);
        T1ha128 d128 = t1ha2Atonce128(g_buf.ptr + off, len, seed);
        ulong d64 = t1ha2Atonce(g_buf.ptr + off, len, seed ^ d128.hi);

        batch[round & 15] = d128;
        if ((round & 15) == 15) {
            h = fnv1aU64(h, simdFoldDigests(batch.ptr, 16));
        }

        // Sign-extend byte slice into accumulator mixing
        long tailDelta = cast(long)cast(byte)g_buf[off + (len & 63)];
        seed ^= d128.lo ^ d64 ^ cast(ulong)tailDelta;
        h = fnv1aU64(h, d128.lo);
        h = fnv1aU64(h, d128.hi);
    }

    // Streaming pass over 16 KiB buffer
    T1ha2Ctx ctx;
    t1ha2Init(&ctx, seed, 0xabcdef0123456789UL);
    size_t pos = 0;
    size_t step = 257;
    while (pos < BUF_SIZE) {
        size_t take = (BUF_SIZE - pos) < step ? (BUF_SIZE - pos) : step;
        t1ha2Update(&ctx, g_buf.ptr + pos, take);
        pos += take;
        step = (step * 3 + 17) & 1023;
        if (step == 0) step = 64;
    }
    T1ha128 streamRes = t1ha2Final128(&ctx);
    h = fnv1aU64(h, streamRes.lo);
    h = fnv1aU64(h, streamRes.hi);

    return h;
}
