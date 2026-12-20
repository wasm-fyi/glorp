module main;

import scan_luts;
import pack;

extern(C) @nogc nothrow:

__gshared short[256] g_block;
__gshared short[256] g_reconstructed;
__gshared short[256] g_linear;
__gshared RunLevelPair[256] g_pairs;

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

private bool verifyBijection(uint N)(const ushort[N] fwd, const ushort[N] inv) {
    bool[N] seen = false;
    for (uint i = 0; i < N; i++) {
        ushort p = fwd[i];
        if (p >= N || seen[p]) return false;
        seen[p] = true;
        if (inv[p] != cast(ushort)i) return false;
    }
    return true;
}

private bool verifyKat() {
    if (!verifyBijection!16(LUT_ZIGZAG_4X4, INV_ZIGZAG_4X4)) return false;
    if (!verifyBijection!64(LUT_ZIGZAG_8X8, INV_ZIGZAG_8X8)) return false;
    if (!verifyBijection!256(LUT_CG_16X16, INV_CG_16X16)) return false;

    // Classic 8x8 JPEG luminance block test
    for (uint i = 0; i < 64; i++) g_block[i] = 0;
    g_block[0] = 42;   // (0,0) -> scan[0]
    g_block[1] = -11;  // (0,1) -> scan[1]
    g_block[8] = 7;    // (1,0) -> scan[2]
    g_block[16] = -3;  // (2,0) -> scan[3]
    g_block[2] = 2;    // (0,2) -> scan[5] (after (1,1)=0 at scan[4])
    g_block[17] = 1;   // (2,1) -> scan[8] (after (0,3)=0 at scan[6], (1,2)=0 at scan[7])

    auto res = scanAndPackBlock(g_block.ptr, LUT_ZIGZAG_8X8.ptr, 64, g_linear.ptr, g_pairs.ptr);
    if (res.numPairs != 6 || res.lastSigIdx != 8) return false;
    if (g_pairs[0].run != 0 || g_pairs[0].level != 42) return false;
    if (g_pairs[4].run != 1 || g_pairs[4].level != 2) return false;
    if (g_pairs[5].run != 2 || g_pairs[5].level != 1) return false;

    unpackAndInverseScan(g_pairs.ptr, res.numPairs, LUT_ZIGZAG_8X8.ptr, 64, g_reconstructed.ptr);
    for (uint i = 0; i < 64; i++) {
        if (g_reconstructed[i] != g_block[i]) return false;
    }
    return true;
}

ulong benchmark() {
    if (!verifyKat()) return 0xDEAD0001UL;

    ulong h = 0xcbf29ce484222325UL;
    static immutable int[4] qps = [12, 28, 48, 80];

    // 1. 4x4 transform blocks (zigzag, vertical, horizontal scan)
    for (uint b = 0; b < 96; b++) {
        uint mode = b % 3;
        const ushort* lut = mode == 0 ? LUT_ZIGZAG_4X4.ptr : (mode == 1 ? LUT_VERT_4X4.ptr : LUT_HORIZ_4X4.ptr);
        synthQuantizedBlock(g_block.ptr, 4, b + 1, qps[b & 3], mode);
        auto res = scanAndPackBlock(g_block.ptr, lut, 16, g_linear.ptr, g_pairs.ptr);
        unpackAndInverseScan(g_pairs.ptr, res.numPairs, lut, 16, g_reconstructed.ptr);
        for (uint i = 0; i < 16; i++) {
            if (g_reconstructed[i] != g_block[i]) return 0xDEAD0002UL;
        }
        h = fnv1a64_u64(h, (cast(ulong)res.numPairs << 32) | res.lastSigIdx);
        h = fnv1a64_u64(h, res.sigMaskLo);
        for (uint p = 0; p < res.numPairs; p++) {
            h = fnv1a64_u64(h, (cast(ulong)g_pairs[p].run << 16) | cast(ushort)g_pairs[p].level);
        }
    }

    // 2. 8x8 transform blocks (zigzag, diagonal up-right, vertical)
    for (uint b = 0; b < 64; b++) {
        uint mode = b % 3;
        const ushort* lut = mode == 0 ? LUT_ZIGZAG_8X8.ptr : (mode == 1 ? LUT_DIAG_8X8.ptr : LUT_VERT_8X8.ptr);
        synthQuantizedBlock(g_block.ptr, 8, b + 200, qps[b & 3], mode);
        auto res = scanAndPackBlock(g_block.ptr, lut, 64, g_linear.ptr, g_pairs.ptr);
        unpackAndInverseScan(g_pairs.ptr, res.numPairs, lut, 64, g_reconstructed.ptr);
        for (uint i = 0; i < 64; i++) {
            if (g_reconstructed[i] != g_block[i]) return 0xDEAD0003UL;
        }
        h = fnv1a64_u64(h, (cast(ulong)res.totalNonZero << 32) | res.totalZeroRuns);
        h = fnv1a64_u64(h, res.sigMaskLo);
        for (uint p = 0; p < res.numPairs; p++) {
            h = fnv1a64_u64(h, (cast(ulong)g_pairs[p].run << 16) | cast(ushort)g_pairs[p].level);
        }
    }

    // 3. 16x16 transform blocks (flat zigzag vs HEVC 4x4-CG diagonal scan)
    for (uint b = 0; b < 32; b++) {
        const ushort* lut = (b & 1) == 0 ? LUT_CG_16X16.ptr : LUT_ZIGZAG_16X16.ptr;
        synthQuantizedBlock(g_block.ptr, 16, b + 500, qps[b & 3], b % 3);
        auto res = scanAndPackBlock(g_block.ptr, lut, 256, g_linear.ptr, g_pairs.ptr);
        unpackAndInverseScan(g_pairs.ptr, res.numPairs, lut, 256, g_reconstructed.ptr);
        for (uint i = 0; i < 256; i++) {
            if (g_reconstructed[i] != g_block[i]) return 0xDEAD0004UL;
        }
        h = fnv1a64_u64(h, res.sigMaskLo ^ res.sigMaskHi);
        h = fnv1a64_u64(h, (cast(ulong)res.numPairs << 16) | res.lastSigIdx);
        for (uint p = 0; p < res.numPairs; p++) {
            h = fnv1a64_u64(h, (cast(ulong)g_pairs[p].run << 16) | cast(ushort)g_pairs[p].level);
        }
    }

    return h;
}
