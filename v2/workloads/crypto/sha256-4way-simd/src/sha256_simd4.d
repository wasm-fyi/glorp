module sha256_simd4;

import core.simd;
import ldc.intrinsics;
import ldc.simd;
import sha256_scalar : SHA256_K, SHA256_IV;

@nogc nothrow:

extern(C) void* memcpy(void* dst, const(void)* src, size_t n);
extern(C) void* memset(void* dst, int c, size_t n);

pragma(inline, true)
private uint4 splat(uint v) {
    uint4 r = v;
    return r;
}

pragma(inline, true)
private uint4 rotr4(uint4 x, uint n) {
    return (x >> n) | (x << (32 - n));
}

// Byte-swap 4 32-bit big-endian words in a uint4 lane register using SIMD128 byte shuffles
pragma(inline, true)
private uint4 bswap4(uint4 v) {
    ubyte16 b = cast(ubyte16)v;
    ubyte16 swapped = shufflevector!(ubyte16,
        3, 2, 1, 0,
        7, 6, 5, 4,
        11, 10, 9, 8,
        15, 14, 13, 12
    )(b, b);
    return cast(uint4)swapped;
}

// Transpose 4x4 matrix of uint4 vectors in-place using i8x16.shuffle
pragma(inline, true)
private void transpose4x4(ref uint4 r0, ref uint4 r1, ref uint4 r2, ref uint4 r3) {
    uint4 t0 = shufflevector!(uint4, 0, 4, 1, 5)(r0, r1);
    uint4 t1 = shufflevector!(uint4, 0, 4, 1, 5)(r2, r3);
    uint4 t2 = shufflevector!(uint4, 2, 6, 3, 7)(r0, r1);
    uint4 t3 = shufflevector!(uint4, 2, 6, 3, 7)(r2, r3);

    r0 = shufflevector!(uint4, 0, 1, 4, 5)(t0, t1);
    r1 = shufflevector!(uint4, 2, 3, 6, 7)(t0, t1);
    r2 = shufflevector!(uint4, 0, 1, 4, 5)(t2, t3);
    r3 = shufflevector!(uint4, 2, 3, 6, 7)(t2, t3);
}

struct Sha256Simd4Ctx {
    uint4[8] state; // state[i][lane] for lane 0..3
}

private void sha256Simd4Init(Sha256Simd4Ctx* ctx) {
    for (size_t i = 0; i < 8; i++) {
        ctx.state[i] = splat(SHA256_IV[i]);
    }
}

private void sha256Simd4Compress(
    Sha256Simd4Ctx* ctx,
    const(ubyte)* b0,
    const(ubyte)* b1,
    const(ubyte)* b2,
    const(ubyte)* b3
) {
    uint4[64] w;

    // Load 4x16 words, transpose 4x4 groups into 4-lane schedule, and byte-swap big-endian
    for (size_t g = 0; g < 16; g += 4) {
        uint4 r0 = loadUnaligned!uint4(cast(const(uint)*)(b0 + g * 4));
        uint4 r1 = loadUnaligned!uint4(cast(const(uint)*)(b1 + g * 4));
        uint4 r2 = loadUnaligned!uint4(cast(const(uint)*)(b2 + g * 4));
        uint4 r3 = loadUnaligned!uint4(cast(const(uint)*)(b3 + g * 4));

        transpose4x4(r0, r1, r2, r3);
        w[g + 0] = bswap4(r0);
        w[g + 1] = bswap4(r1);
        w[g + 2] = bswap4(r2);
        w[g + 3] = bswap4(r3);
    }

    for (size_t i = 16; i < 64; i++) {
        uint4 w15 = w[i - 15];
        uint4 w2  = w[i - 2];
        uint4 s0 = rotr4(w15, 7) ^ rotr4(w15, 18) ^ (w15 >> 3);
        uint4 s1 = rotr4(w2, 17) ^ rotr4(w2, 19) ^ (w2 >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }

    uint4 a = ctx.state[0];
    uint4 b = ctx.state[1];
    uint4 c = ctx.state[2];
    uint4 d = ctx.state[3];
    uint4 e = ctx.state[4];
    uint4 f = ctx.state[5];
    uint4 g = ctx.state[6];
    uint4 h = ctx.state[7];

    for (size_t i = 0; i < 64; i++) {
        uint4 S1 = rotr4(e, 6) ^ rotr4(e, 11) ^ rotr4(e, 25);
        uint4 ch = (e & f) ^ ((~e) & g);
        uint4 temp1 = h + S1 + ch + splat(SHA256_K[i]) + w[i];
        uint4 S0 = rotr4(a, 2) ^ rotr4(a, 13) ^ rotr4(a, 22);
        uint4 maj = (a & b) ^ (a & c) ^ (b & c);
        uint4 temp2 = S0 + maj;

        h = g;
        g = f;
        f = e;
        e = d + temp1;
        d = c;
        c = b;
        b = a;
        a = temp1 + temp2;
    }

    ctx.state[0] += a;
    ctx.state[1] += b;
    ctx.state[2] += c;
    ctx.state[3] += d;
    ctx.state[4] += e;
    ctx.state[5] += f;
    ctx.state[6] += g;
    ctx.state[7] += h;
}

private size_t buildPaddedBlocks(const(ubyte)* msg, size_t len, ubyte* scratch, size_t* outBlocks) {
    // Returns padded byte count (multiple of 64) using bulk-memory copy/fill
    if (len > 0) {
        memcpy(scratch, msg, len);
    }
    scratch[len] = 0x80;
    size_t pos = len + 1;
    size_t rem = pos & 63;
    size_t padZeros = (rem <= 56) ? (56 - rem) : (64 - rem + 56);
    if (padZeros > 0) {
        memset(scratch + pos, 0, padZeros);
        pos += padZeros;
    }
    ulong bits = cast(ulong)len * 8;
    scratch[pos + 0] = cast(ubyte)(bits >> 56);
    scratch[pos + 1] = cast(ubyte)(bits >> 48);
    scratch[pos + 2] = cast(ubyte)(bits >> 40);
    scratch[pos + 3] = cast(ubyte)(bits >> 32);
    scratch[pos + 4] = cast(ubyte)(bits >> 24);
    scratch[pos + 5] = cast(ubyte)(bits >> 16);
    scratch[pos + 6] = cast(ubyte)(bits >> 8);
    scratch[pos + 7] = cast(ubyte)(bits);
    pos += 8;
    *outBlocks = pos >> 6;
    return pos;
}

pragma(inline, true)
private void storeBe32(ubyte* p, uint v) {
    p[0] = cast(ubyte)(v >> 24);
    p[1] = cast(ubyte)(v >> 16);
    p[2] = cast(ubyte)(v >> 8);
    p[3] = cast(ubyte)(v);
}

// Hashes 4 independent buffers (up to maxBytes each, padded independently) concurrently in SIMD lanes.
// scratch must hold 4 * ((maxLen + 72) & ~63) bytes.
void sha256Hash4Way(
    const(ubyte)*[4] msgs,
    const(size_t)[4] lens,
    ubyte*[4] digests,
    ubyte* scratch,
    size_t scratchStride
) {
    size_t[4] blocks;
    size_t maxBlocks = 0;
    for (size_t k = 0; k < 4; k++) {
        buildPaddedBlocks(msgs[k], lens[k], scratch + k * scratchStride, &blocks[k]);
        if (blocks[k] > maxBlocks) maxBlocks = blocks[k];
    }

    Sha256Simd4Ctx ctx;
    sha256Simd4Init(&ctx);

    // Save state snapshot per lane once that lane finishes its last block
    uint[8][4] doneDigest;
    bool[4] finished = [false, false, false, false];

    ubyte[64] dummyBlock;
    memset(dummyBlock.ptr, 0, 64);

    for (size_t blk = 0; blk < maxBlocks; blk++) {
        const(ubyte)*[4] ptrs;
        for (size_t k = 0; k < 4; k++) {
            if (blk < blocks[k]) {
                ptrs[k] = scratch + k * scratchStride + blk * 64;
            } else {
                ptrs[k] = dummyBlock.ptr;
            }
        }
        sha256Simd4Compress(&ctx, ptrs[0], ptrs[1], ptrs[2], ptrs[3]);
        for (size_t k = 0; k < 4; k++) {
            if (!finished[k] && blk + 1 == blocks[k]) {
                for (size_t w = 0; w < 8; w++) {
                    doneDigest[k][w] = ctx.state[w][k];
                }
                finished[k] = true;
            }
        }
    }

    for (size_t k = 0; k < 4; k++) {
        for (size_t w = 0; w < 8; w++) {
            storeBe32(digests[k] + w * 4, doneDigest[k][w]);
        }
    }
}
