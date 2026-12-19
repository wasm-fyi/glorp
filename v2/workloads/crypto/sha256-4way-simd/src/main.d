module main;

import sha256_scalar;
import sha256_simd4;

extern(C) @nogc nothrow:

private enum size_t MAX_BUF = 4096;
private enum size_t SCRATCH_STRIDE = MAX_BUF + 128;

private __gshared ubyte[MAX_BUF][4] g_msgs;
private __gshared ubyte[SCRATCH_STRIDE * 4] g_scratch;

private ulong fnv1aU64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xffUL;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong fnv1aBytes(ulong h, const(ubyte)* p, size_t n) {
    for (size_t i = 0; i < n; i++) {
        h ^= cast(ulong)p[i];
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

private uint verifyFipsKat() {
    // NIST FIPS 180-4 SHA-256 test vectors
    static immutable ubyte[32] expEmpty = [
        0xe3, 0xb0, 0xc4, 0x42, 0x98, 0xfc, 0x1c, 0x14,
        0x9a, 0xfb, 0xf4, 0xc8, 0x99, 0x6f, 0xb9, 0x24,
        0x27, 0xae, 0x41, 0xe4, 0x64, 0x9b, 0x93, 0x4c,
        0xa4, 0x95, 0x99, 0x1b, 0x78, 0x52, 0xb8, 0x55
    ];
    static immutable ubyte[3] msgAbc = ['a', 'b', 'c'];
    static immutable ubyte[32] expAbc = [
        0xba, 0x78, 0x16, 0xbf, 0x8f, 0x01, 0xcf, 0xea,
        0x41, 0x41, 0x40, 0xde, 0x5d, 0xae, 0x22, 0x23,
        0xb0, 0x03, 0x61, 0xa3, 0x96, 0x17, 0x7a, 0x9c,
        0xb4, 0x10, 0xff, 0x61, 0xf2, 0x00, 0x15, 0xad
    ];
    static immutable char[56] msg448 = "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq";
    static immutable ubyte[32] exp448 = [
        0x24, 0x8d, 0x6a, 0x61, 0xd2, 0x06, 0x38, 0xb8,
        0xe5, 0xc0, 0x26, 0x93, 0x0c, 0x3e, 0x60, 0x39,
        0xa3, 0x3c, 0xe4, 0x59, 0x64, 0xff, 0x21, 0x67,
        0xf6, 0xec, 0xed, 0xd4, 0x19, 0xdb, 0x06, 0xc1
    ];
    static immutable char[112] msg896 = "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu";
    static immutable ubyte[32] exp896 = [
        0xcf, 0x5b, 0x16, 0xa7, 0x78, 0xaf, 0x83, 0x80,
        0x03, 0x6c, 0xe5, 0x9e, 0x7b, 0x04, 0x92, 0x37,
        0x0b, 0x24, 0x9b, 0x11, 0xe8, 0xf0, 0x7a, 0x51,
        0xaf, 0xac, 0x45, 0x03, 0x7a, 0xfe, 0xe9, 0xd1
    ];

    ubyte[32][4] digests;
    const(ubyte)*[4] msgs = [
        msgAbc.ptr,
        msgAbc.ptr,
        cast(const(ubyte)*)msg448.ptr,
        cast(const(ubyte)*)msg896.ptr
    ];
    size_t[4] lens = [0, 3, 56, 112];
    ubyte*[4] dptrs = [digests[0].ptr, digests[1].ptr, digests[2].ptr, digests[3].ptr];

    sha256Hash4Way(msgs, lens, dptrs, g_scratch.ptr, SCRATCH_STRIDE);

    for (size_t i = 0; i < 32; i++) {
        if (digests[0][i] != expEmpty[i]) return 0xBAD00001u;
        if (digests[1][i] != expAbc[i])   return 0xBAD00002u;
        if (digests[2][i] != exp448[i])   return 0xBAD00003u;
        if (digests[3][i] != exp896[i])   return 0xBAD00004u;
    }
    return 1u;
}

ulong benchmark() {
    ulong h = 14695981039346656037UL;
    ulong rng = 0x25641a7e53f001UL;

    uint kat = verifyFipsKat();
    h = fnv1aU64(h, cast(ulong)kat);
    if (kat != 1u) return h;

    // Populate 4 independent deterministic buffers
    for (size_t lane = 0; lane < 4; lane++) {
        for (size_t i = 0; i < MAX_BUF; i += 8) {
            ulong v = splitmix64(&rng);
            for (size_t b = 0; b < 8; b++) {
                g_msgs[lane][i + b] = cast(ubyte)(v >> (b * 8));
            }
        }
    }

    // 1. Differential verification against scalar SHA-256 across boundary lengths
    static immutable size_t[4][4] testGroups = [
        [0, 1, 55, 56],
        [63, 64, 65, 119],
        [120, 128, 511, 1024],
        [177, 1337, 2501, 4096]
    ];

    ubyte[32][4] simdDigests;
    ubyte[32] refDigest;

    for (size_t g = 0; g < 4; g++) {
        const(ubyte)*[4] msgs = [g_msgs[0].ptr, g_msgs[1].ptr, g_msgs[2].ptr, g_msgs[3].ptr];
        size_t[4] lens = [testGroups[g][0], testGroups[g][1], testGroups[g][2], testGroups[g][3]];
        ubyte*[4] dptrs = [simdDigests[0].ptr, simdDigests[1].ptr, simdDigests[2].ptr, simdDigests[3].ptr];

        sha256Hash4Way(msgs, lens, dptrs, g_scratch.ptr, SCRATCH_STRIDE);

        for (size_t k = 0; k < 4; k++) {
            sha256Scalar(msgs[k], lens[k], refDigest.ptr);
            uint match = 1u;
            for (size_t i = 0; i < 32; i++) {
                if (simdDigests[k][i] != refDigest[i]) match = 0u;
            }
            h = fnv1aU64(h, cast(ulong)match);
            h = fnv1aBytes(h, simdDigests[k].ptr, 32);
        }
    }

    // 2. High-throughput 4-way SIMD compression rounds (4x 4096B per round x 8 rounds = 128 KiB)
    for (size_t r = 0; r < 8; r++) {
        const(ubyte)*[4] msgs = [g_msgs[0].ptr, g_msgs[1].ptr, g_msgs[2].ptr, g_msgs[3].ptr];
        size_t[4] lens = [MAX_BUF, MAX_BUF - 13 * r, MAX_BUF - 7 * r, MAX_BUF - 31 * r];
        ubyte*[4] dptrs = [simdDigests[0].ptr, simdDigests[1].ptr, simdDigests[2].ptr, simdDigests[3].ptr];

        sha256Hash4Way(msgs, lens, dptrs, g_scratch.ptr, SCRATCH_STRIDE);
        for (size_t k = 0; k < 4; k++) {
            h = fnv1aBytes(h, simdDigests[k].ptr, 32);
            // Chain first 32 bytes back into lane message head for next round
            for (size_t i = 0; i < 32; i++) {
                g_msgs[k][i] ^= simdDigests[k][i];
            }
        }
    }

    return h;
}
