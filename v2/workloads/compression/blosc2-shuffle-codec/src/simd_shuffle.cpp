#include "simd_shuffle.hpp"
#include <wasm_simd128.h>
#include <string.h>

namespace blosc2 {

static void shuffle_generic(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst) {
    const size_t nelems = blocksize / typesize;
    for (size_t i = 0; i < nelems; ++i) {
        for (size_t j = 0; j < typesize; ++j) {
            dst[j * nelems + i] = src[i * typesize + j];
        }
    }
    const size_t rem = blocksize - nelems * typesize;
    if (rem > 0) {
        memcpy(dst + nelems * typesize, src + nelems * typesize, rem);
    }
}

static void unshuffle_generic(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst) {
    const size_t nelems = blocksize / typesize;
    for (size_t i = 0; i < nelems; ++i) {
        for (size_t j = 0; j < typesize; ++j) {
            dst[i * typesize + j] = src[j * nelems + i];
        }
    }
    const size_t rem = blocksize - nelems * typesize;
    if (rem > 0) {
        memcpy(dst + nelems * typesize, src + nelems * typesize, rem);
    }
}

// 2-byte SIMD128 shuffle: 16 elements (32 bytes) per iteration -> 2 transposed 16-byte stores
static void shuffle2_simd128(size_t blocksize, const uint8_t* src, uint8_t* dst) {
    const size_t nelems = blocksize / 2;
    const size_t vec_elems = nelems & ~(size_t)15;
    uint8_t* p0 = dst;
    uint8_t* p1 = dst + nelems;

    for (size_t i = 0; i < vec_elems; i += 16) {
        v128_t r0 = wasm_v128_load(src + i * 2);
        v128_t r1 = wasm_v128_load(src + i * 2 + 16);
        v128_t o0 = wasm_i8x16_shuffle(r0, r1, 0,2,4,6,8,10,12,14, 16,18,20,22,24,26,28,30);
        v128_t o1 = wasm_i8x16_shuffle(r0, r1, 1,3,5,7,9,11,13,15, 17,19,21,23,25,27,29,31);
        wasm_v128_store(p0 + i, o0);
        wasm_v128_store(p1 + i, o1);
    }
    for (size_t i = vec_elems; i < nelems; ++i) {
        p0[i] = src[i * 2];
        p1[i] = src[i * 2 + 1];
    }
    const size_t tail = blocksize - nelems * 2;
    if (tail) memcpy(dst + nelems * 2, src + nelems * 2, tail);
}

static void unshuffle2_simd128(size_t blocksize, const uint8_t* src, uint8_t* dst) {
    const size_t nelems = blocksize / 2;
    const size_t vec_elems = nelems & ~(size_t)15;
    const uint8_t* p0 = src;
    const uint8_t* p1 = src + nelems;

    for (size_t i = 0; i < vec_elems; i += 16) {
        v128_t a = wasm_v128_load(p0 + i);
        v128_t b = wasm_v128_load(p1 + i);
        v128_t r0 = wasm_i8x16_shuffle(a, b, 0,16, 1,17, 2,18, 3,19, 4,20, 5,21, 6,22, 7,23);
        v128_t r1 = wasm_i8x16_shuffle(a, b, 8,24, 9,25, 10,26, 11,27, 12,28, 13,29, 14,30, 15,31);
        wasm_v128_store(dst + i * 2, r0);
        wasm_v128_store(dst + i * 2 + 16, r1);
    }
    for (size_t i = vec_elems; i < nelems; ++i) {
        dst[i * 2]     = p0[i];
        dst[i * 2 + 1] = p1[i];
    }
    const size_t tail = blocksize - nelems * 2;
    if (tail) memcpy(dst + nelems * 2, src + nelems * 2, tail);
}

// 4-byte SIMD128 shuffle: 16 elements (64 bytes) per iteration -> 4 transposed 16-byte stores
static void shuffle4_simd128(size_t blocksize, const uint8_t* src, uint8_t* dst) {
    const size_t nelems = blocksize / 4;
    const size_t vec_elems = nelems & ~(size_t)15;
    uint8_t* p0 = dst;
    uint8_t* p1 = dst + nelems;
    uint8_t* p2 = dst + nelems * 2;
    uint8_t* p3 = dst + nelems * 3;

    for (size_t i = 0; i < vec_elems; i += 16) {
        const uint8_t* in = src + i * 4;
        v128_t r0 = wasm_v128_load(in);
        v128_t r1 = wasm_v128_load(in + 16);
        v128_t r2 = wasm_v128_load(in + 32);
        v128_t r3 = wasm_v128_load(in + 48);

        v128_t t0 = wasm_i8x16_shuffle(r0, r1, 0,4,8,12, 16,20,24,28, 1,5,9,13, 17,21,25,29);
        v128_t t1 = wasm_i8x16_shuffle(r0, r1, 2,6,10,14, 18,22,26,30, 3,7,11,15, 19,23,27,31);
        v128_t t2 = wasm_i8x16_shuffle(r2, r3, 0,4,8,12, 16,20,24,28, 1,5,9,13, 17,21,25,29);
        v128_t t3 = wasm_i8x16_shuffle(r2, r3, 2,6,10,14, 18,22,26,30, 3,7,11,15, 19,23,27,31);

        wasm_v128_store(p0 + i, wasm_i64x2_shuffle(t0, t2, 0, 2));
        wasm_v128_store(p1 + i, wasm_i64x2_shuffle(t0, t2, 1, 3));
        wasm_v128_store(p2 + i, wasm_i64x2_shuffle(t1, t3, 0, 2));
        wasm_v128_store(p3 + i, wasm_i64x2_shuffle(t1, t3, 1, 3));
    }
    for (size_t i = vec_elems; i < nelems; ++i) {
        p0[i] = src[i * 4 + 0];
        p1[i] = src[i * 4 + 1];
        p2[i] = src[i * 4 + 2];
        p3[i] = src[i * 4 + 3];
    }
    const size_t tail = blocksize - nelems * 4;
    if (tail) memcpy(dst + nelems * 4, src + nelems * 4, tail);
}

static void unshuffle4_simd128(size_t blocksize, const uint8_t* src, uint8_t* dst) {
    const size_t nelems = blocksize / 4;
    const size_t vec_elems = nelems & ~(size_t)15;
    const uint8_t* p0 = src;
    const uint8_t* p1 = src + nelems;
    const uint8_t* p2 = src + nelems * 2;
    const uint8_t* p3 = src + nelems * 3;

    for (size_t i = 0; i < vec_elems; i += 16) {
        v128_t b0 = wasm_v128_load(p0 + i);
        v128_t b1 = wasm_v128_load(p1 + i);
        v128_t b2 = wasm_v128_load(p2 + i);
        v128_t b3 = wasm_v128_load(p3 + i);

        v128_t lo01 = wasm_i8x16_shuffle(b0, b1, 0,16, 1,17, 2,18, 3,19, 4,20, 5,21, 6,22, 7,23);
        v128_t hi01 = wasm_i8x16_shuffle(b0, b1, 8,24, 9,25, 10,26, 11,27, 12,28, 13,29, 14,30, 15,31);
        v128_t lo23 = wasm_i8x16_shuffle(b2, b3, 0,16, 1,17, 2,18, 3,19, 4,20, 5,21, 6,22, 7,23);
        v128_t hi23 = wasm_i8x16_shuffle(b2, b3, 8,24, 9,25, 10,26, 11,27, 12,28, 13,29, 14,30, 15,31);

        uint8_t* out = dst + i * 4;
        wasm_v128_store(out,      wasm_i16x8_shuffle(lo01, lo23, 0,8, 1,9, 2,10, 3,11));
        wasm_v128_store(out + 16, wasm_i16x8_shuffle(lo01, lo23, 4,12, 5,13, 6,14, 7,15));
        wasm_v128_store(out + 32, wasm_i16x8_shuffle(hi01, hi23, 0,8, 1,9, 2,10, 3,11));
        wasm_v128_store(out + 48, wasm_i16x8_shuffle(hi01, hi23, 4,12, 5,13, 6,14, 7,15));
    }
    for (size_t i = vec_elems; i < nelems; ++i) {
        dst[i * 4 + 0] = p0[i];
        dst[i * 4 + 1] = p1[i];
        dst[i * 4 + 2] = p2[i];
        dst[i * 4 + 3] = p3[i];
    }
    const size_t tail = blocksize - nelems * 4;
    if (tail) memcpy(dst + nelems * 4, src + nelems * 4, tail);
}

// 8-byte SIMD128 shuffle: 16 elements (128 bytes) per iteration -> 8 transposed 16-byte stores
static void shuffle8_simd128(size_t blocksize, const uint8_t* src, uint8_t* dst) {
    const size_t nelems = blocksize / 8;
    const size_t vec_elems = nelems & ~(size_t)15;

    for (size_t i = 0; i < vec_elems; i += 16) {
        const uint8_t* in = src + i * 8;
        v128_t v0 = wasm_v128_load(in);
        v128_t v1 = wasm_v128_load(in + 16);
        v128_t v2 = wasm_v128_load(in + 32);
        v128_t v3 = wasm_v128_load(in + 48);
        v128_t v4 = wasm_v128_load(in + 64);
        v128_t v5 = wasm_v128_load(in + 80);
        v128_t v6 = wasm_v128_load(in + 96);
        v128_t v7 = wasm_v128_load(in + 112);

        // Stage 1: pack 4 elements per pair into low bytes [0..3] and high bytes [4..7]
        v128_t a0 = wasm_i8x16_shuffle(v0, v1, 0,8,16,24, 1,9,17,25, 2,10,18,26, 3,11,19,27);
        v128_t b0 = wasm_i8x16_shuffle(v0, v1, 4,12,20,28, 5,13,21,29, 6,14,22,30, 7,15,23,31);
        v128_t a1 = wasm_i8x16_shuffle(v2, v3, 0,8,16,24, 1,9,17,25, 2,10,18,26, 3,11,19,27);
        v128_t b1 = wasm_i8x16_shuffle(v2, v3, 4,12,20,28, 5,13,21,29, 6,14,22,30, 7,15,23,31);
        v128_t a2 = wasm_i8x16_shuffle(v4, v5, 0,8,16,24, 1,9,17,25, 2,10,18,26, 3,11,19,27);
        v128_t b2 = wasm_i8x16_shuffle(v4, v5, 4,12,20,28, 5,13,21,29, 6,14,22,30, 7,15,23,31);
        v128_t a3 = wasm_i8x16_shuffle(v6, v7, 0,8,16,24, 1,9,17,25, 2,10,18,26, 3,11,19,27);
        v128_t b3 = wasm_i8x16_shuffle(v6, v7, 4,12,20,28, 5,13,21,29, 6,14,22,30, 7,15,23,31);

        // Stage 2: 4x4 transpose of 32-bit chunks for planes 0..3
        v128_t u0 = wasm_i32x4_shuffle(a0, a1, 0, 4, 1, 5);
        v128_t u1 = wasm_i32x4_shuffle(a0, a1, 2, 6, 3, 7);
        v128_t u2 = wasm_i32x4_shuffle(a2, a3, 0, 4, 1, 5);
        v128_t u3 = wasm_i32x4_shuffle(a2, a3, 2, 6, 3, 7);

        wasm_v128_store(dst + nelems * 0 + i, wasm_i64x2_shuffle(u0, u2, 0, 2));
        wasm_v128_store(dst + nelems * 1 + i, wasm_i64x2_shuffle(u0, u2, 1, 3));
        wasm_v128_store(dst + nelems * 2 + i, wasm_i64x2_shuffle(u1, u3, 0, 2));
        wasm_v128_store(dst + nelems * 3 + i, wasm_i64x2_shuffle(u1, u3, 1, 3));

        // Stage 2: 4x4 transpose of 32-bit chunks for planes 4..7
        v128_t w0 = wasm_i32x4_shuffle(b0, b1, 0, 4, 1, 5);
        v128_t w1 = wasm_i32x4_shuffle(b0, b1, 2, 6, 3, 7);
        v128_t w2 = wasm_i32x4_shuffle(b2, b3, 0, 4, 1, 5);
        v128_t w3 = wasm_i32x4_shuffle(b2, b3, 2, 6, 3, 7);

        wasm_v128_store(dst + nelems * 4 + i, wasm_i64x2_shuffle(w0, w2, 0, 2));
        wasm_v128_store(dst + nelems * 5 + i, wasm_i64x2_shuffle(w0, w2, 1, 3));
        wasm_v128_store(dst + nelems * 6 + i, wasm_i64x2_shuffle(w1, w3, 0, 2));
        wasm_v128_store(dst + nelems * 7 + i, wasm_i64x2_shuffle(w1, w3, 1, 3));
    }
    for (size_t i = vec_elems; i < nelems; ++i) {
        for (size_t j = 0; j < 8; ++j) {
            dst[j * nelems + i] = src[i * 8 + j];
        }
    }
    const size_t tail = blocksize - nelems * 8;
    if (tail) memcpy(dst + nelems * 8, src + nelems * 8, tail);
}

static void unshuffle8_simd128(size_t blocksize, const uint8_t* src, uint8_t* dst) {
    const size_t nelems = blocksize / 8;
    const size_t vec_elems = nelems & ~(size_t)15;

    for (size_t i = 0; i < vec_elems; i += 16) {
        v128_t p0 = wasm_v128_load(src + nelems * 0 + i);
        v128_t p1 = wasm_v128_load(src + nelems * 1 + i);
        v128_t p2 = wasm_v128_load(src + nelems * 2 + i);
        v128_t p3 = wasm_v128_load(src + nelems * 3 + i);
        v128_t p4 = wasm_v128_load(src + nelems * 4 + i);
        v128_t p5 = wasm_v128_load(src + nelems * 5 + i);
        v128_t p6 = wasm_v128_load(src + nelems * 6 + i);
        v128_t p7 = wasm_v128_load(src + nelems * 7 + i);

        // Interleave byte pairs -> 16-bit halves
        v128_t lo01 = wasm_i8x16_shuffle(p0, p1, 0,16, 1,17, 2,18, 3,19, 4,20, 5,21, 6,22, 7,23);
        v128_t hi01 = wasm_i8x16_shuffle(p0, p1, 8,24, 9,25, 10,26, 11,27, 12,28, 13,29, 14,30, 15,31);
        v128_t lo23 = wasm_i8x16_shuffle(p2, p3, 0,16, 1,17, 2,18, 3,19, 4,20, 5,21, 6,22, 7,23);
        v128_t hi23 = wasm_i8x16_shuffle(p2, p3, 8,24, 9,25, 10,26, 11,27, 12,28, 13,29, 14,30, 15,31);
        v128_t lo45 = wasm_i8x16_shuffle(p4, p5, 0,16, 1,17, 2,18, 3,19, 4,20, 5,21, 6,22, 7,23);
        v128_t hi45 = wasm_i8x16_shuffle(p4, p5, 8,24, 9,25, 10,26, 11,27, 12,28, 13,29, 14,30, 15,31);
        v128_t lo67 = wasm_i8x16_shuffle(p6, p7, 0,16, 1,17, 2,18, 3,19, 4,20, 5,21, 6,22, 7,23);
        v128_t hi67 = wasm_i8x16_shuffle(p6, p7, 8,24, 9,25, 10,26, 11,27, 12,28, 13,29, 14,30, 15,31);

        // Interleave 16-bit halves -> 32-bit low/high halves
        v128_t l0 = wasm_i16x8_shuffle(lo01, lo23, 0,8, 1,9, 2,10, 3,11);
        v128_t l1 = wasm_i16x8_shuffle(lo01, lo23, 4,12, 5,13, 6,14, 7,15);
        v128_t l2 = wasm_i16x8_shuffle(hi01, hi23, 0,8, 1,9, 2,10, 3,11);
        v128_t l3 = wasm_i16x8_shuffle(hi01, hi23, 4,12, 5,13, 6,14, 7,15);

        v128_t h0 = wasm_i16x8_shuffle(lo45, lo67, 0,8, 1,9, 2,10, 3,11);
        v128_t h1 = wasm_i16x8_shuffle(lo45, lo67, 4,12, 5,13, 6,14, 7,15);
        v128_t h2 = wasm_i16x8_shuffle(hi45, hi67, 0,8, 1,9, 2,10, 3,11);
        v128_t h3 = wasm_i16x8_shuffle(hi45, hi67, 4,12, 5,13, 6,14, 7,15);

        // Interleave 32-bit halves -> final 64-bit elements
        uint8_t* out = dst + i * 8;
        wasm_v128_store(out,       wasm_i32x4_shuffle(l0, h0, 0, 4, 1, 5));
        wasm_v128_store(out + 16,  wasm_i32x4_shuffle(l0, h0, 2, 6, 3, 7));
        wasm_v128_store(out + 32,  wasm_i32x4_shuffle(l1, h1, 0, 4, 1, 5));
        wasm_v128_store(out + 48,  wasm_i32x4_shuffle(l1, h1, 2, 6, 3, 7));
        wasm_v128_store(out + 64,  wasm_i32x4_shuffle(l2, h2, 0, 4, 1, 5));
        wasm_v128_store(out + 80,  wasm_i32x4_shuffle(l2, h2, 2, 6, 3, 7));
        wasm_v128_store(out + 96,  wasm_i32x4_shuffle(l3, h3, 0, 4, 1, 5));
        wasm_v128_store(out + 112, wasm_i32x4_shuffle(l3, h3, 2, 6, 3, 7));
    }
    for (size_t i = vec_elems; i < nelems; ++i) {
        for (size_t j = 0; j < 8; ++j) {
            dst[i * 8 + j] = src[j * nelems + i];
        }
    }
    const size_t tail = blocksize - nelems * 8;
    if (tail) memcpy(dst + nelems * 8, src + nelems * 8, tail);
}

void shuffle_simd128(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst) {
    if (typesize == 1) {
        memcpy(dst, src, blocksize);
    } else if (typesize == 2) {
        shuffle2_simd128(blocksize, src, dst);
    } else if (typesize == 4) {
        shuffle4_simd128(blocksize, src, dst);
    } else if (typesize == 8) {
        shuffle8_simd128(blocksize, src, dst);
    } else {
        shuffle_generic(typesize, blocksize, src, dst);
    }
}

void unshuffle_simd128(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst) {
    if (typesize == 1) {
        memcpy(dst, src, blocksize);
    } else if (typesize == 2) {
        unshuffle2_simd128(blocksize, src, dst);
    } else if (typesize == 4) {
        unshuffle4_simd128(blocksize, src, dst);
    } else if (typesize == 8) {
        unshuffle8_simd128(blocksize, src, dst);
    } else {
        unshuffle_generic(typesize, blocksize, src, dst);
    }
}

// ============================================================================
// Blosc2 SIMD128 Bit-Shuffle: Byte-shuffle -> 16-byte SIMD bit-plane transpose
// ============================================================================
static void transpose_bits_16x8_fwd(const uint8_t* in, uint8_t* out, size_t nbytes) {
    const size_t nblocks = nbytes / 16;
    const size_t plane_stride = nblocks * 2; // 2 bytes (16 bits) per 16-byte chunk

    for (size_t blk = 0; blk < nblocks; ++blk) {
        v128_t x = wasm_v128_load(in + blk * 16);
        for (int b = 7; b >= 0; --b) {
            uint16_t mask = static_cast<uint16_t>(wasm_i8x16_bitmask(x));
            uint8_t* plane = out + static_cast<size_t>(b) * plane_stride + blk * 2;
            plane[0] = static_cast<uint8_t>(mask & 0xffu);
            plane[1] = static_cast<uint8_t>((mask >> 8) & 0xffu);
            x = wasm_i8x16_shl(x, 1);
        }
    }
    const size_t tail = nbytes - nblocks * 16;
    if (tail > 0) {
        memcpy(out + nblocks * 16, in + nblocks * 16, tail);
    }
}

static void transpose_bits_16x8_inv(const uint8_t* in, uint8_t* out, size_t nbytes) {
    const size_t nblocks = nbytes / 16;
    const size_t plane_stride = nblocks * 2;
    const v128_t bit_sel = wasm_u8x16_const(1,2,4,8,16,32,64,128, 1,2,4,8,16,32,64,128);
    const v128_t zero = wasm_i8x16_splat(0);

    for (size_t blk = 0; blk < nblocks; ++blk) {
        v128_t acc = zero;
        for (int b = 0; b < 8; ++b) {
            const uint8_t* plane = in + static_cast<size_t>(b) * plane_stride + blk * 2;
            const uint8_t lo = plane[0];
            const uint8_t hi = plane[1];
            // Broadcast lo across lanes 0..7 and hi across lanes 8..15
            v128_t vlo = wasm_i8x16_splat(static_cast<int8_t>(lo));
            v128_t vhi = wasm_i8x16_splat(static_cast<int8_t>(hi));
            v128_t bytes = wasm_i64x2_shuffle(vlo, vhi, 0, 2);
            v128_t has_bit = wasm_i8x16_ne(wasm_v128_and(bytes, bit_sel), zero);
            v128_t bit_val = wasm_v128_and(has_bit, wasm_i8x16_splat(static_cast<int8_t>(1 << b)));
            acc = wasm_v128_or(acc, bit_val);
        }
        wasm_v128_store(out + blk * 16, acc);
    }
    const size_t tail = nbytes - nblocks * 16;
    if (tail > 0) {
        memcpy(out + nblocks * 16, in + nblocks * 16, tail);
    }
}

void bitshuffle_simd128(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst, uint8_t* scratch) {
    shuffle_simd128(typesize, blocksize, src, scratch);
    const size_t nelems = blocksize / typesize;
    for (size_t lane = 0; lane < typesize; ++lane) {
        transpose_bits_16x8_fwd(scratch + lane * nelems, dst + lane * nelems, nelems);
    }
    const size_t tail = blocksize - nelems * typesize;
    if (tail > 0) memcpy(dst + nelems * typesize, scratch + nelems * typesize, tail);
}

void bitunshuffle_simd128(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst, uint8_t* scratch) {
    const size_t nelems = blocksize / typesize;
    for (size_t lane = 0; lane < typesize; ++lane) {
        transpose_bits_16x8_inv(src + lane * nelems, scratch + lane * nelems, nelems);
    }
    const size_t tail = blocksize - nelems * typesize;
    if (tail > 0) memcpy(scratch + nelems * typesize, src + nelems * typesize, tail);
    unshuffle_simd128(typesize, blocksize, scratch, dst);
}

// ============================================================================
// Blosc2 SIMD128 Columnar Delta Filter (element-wise first differences)
// ============================================================================
void delta_encode_simd128(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst) {
    if (typesize == 4 && blocksize >= 16) {
        const size_t n = blocksize / 4;
        const int32_t* in = reinterpret_cast<const int32_t*>(src);
        int32_t* out = reinterpret_cast<int32_t*>(dst);
        out[0] = in[0];
        size_t i = 1;
        // Vectorized 4-lane adjacent differences: [x[i]-x[i-1], x[i+1]-x[i], x[i+2]-x[i+1], x[i+3]-x[i+2]]
        for (; i + 4 <= n; i += 4) {
            v128_t cur  = wasm_v128_load(in + i);
            v128_t prev = wasm_v128_load(in + i - 1);
            wasm_v128_store(out + i, wasm_i32x4_sub(cur, prev));
        }
        for (; i < n; ++i) {
            out[i] = static_cast<int32_t>(static_cast<uint32_t>(in[i]) - static_cast<uint32_t>(in[i - 1]));
        }
        return;
    }
    if (typesize == 2 && blocksize >= 16) {
        const size_t n = blocksize / 2;
        const int16_t* in = reinterpret_cast<const int16_t*>(src);
        int16_t* out = reinterpret_cast<int16_t*>(dst);
        out[0] = in[0];
        size_t i = 1;
        for (; i + 8 <= n; i += 8) {
            v128_t cur  = wasm_v128_load(in + i);
            v128_t prev = wasm_v128_load(in + i - 1);
            wasm_v128_store(out + i, wasm_i16x8_sub(cur, prev));
        }
        for (; i < n; ++i) {
            out[i] = static_cast<int16_t>(static_cast<uint16_t>(in[i]) - static_cast<uint16_t>(in[i - 1]));
        }
        return;
    }
    // Byte-wise fallback
    if (blocksize == 0) return;
    dst[0] = src[0];
    for (size_t i = 1; i < blocksize; ++i) {
        dst[i] = static_cast<uint8_t>(src[i] - src[i - 1]);
    }
}

void delta_decode_simd128(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst) {
    if (typesize == 4 && blocksize >= 16) {
        const size_t n = blocksize / 4;
        const int32_t* in = reinterpret_cast<const int32_t*>(src);
        int32_t* out = reinterpret_cast<int32_t*>(dst);
        uint32_t acc = static_cast<uint32_t>(in[0]);
        out[0] = static_cast<int32_t>(acc);
        // SIMD Hillis-Steele prefix sum per 4-lane chunk!
        const v128_t zero = wasm_i32x4_splat(0);
        size_t i = 1;
        for (; i + 4 <= n; i += 4) {
            v128_t d = wasm_v128_load(in + i);
            // Prefix sum within 4 lanes
            v128_t s1 = wasm_i32x4_add(d, wasm_i32x4_shuffle(zero, d, 0, 4, 5, 6));
            v128_t s2 = wasm_i32x4_add(s1, wasm_i32x4_shuffle(zero, s1, 0, 1, 4, 5));
            v128_t res = wasm_i32x4_add(s2, wasm_i32x4_splat(static_cast<int32_t>(acc)));
            wasm_v128_store(out + i, res);
            acc = static_cast<uint32_t>(wasm_i32x4_extract_lane(res, 3));
        }
        for (; i < n; ++i) {
            acc += static_cast<uint32_t>(in[i]);
            out[i] = static_cast<int32_t>(acc);
        }
        return;
    }
    if (typesize == 2 && blocksize >= 16) {
        const size_t n = blocksize / 2;
        const int16_t* in = reinterpret_cast<const int16_t*>(src);
        int16_t* out = reinterpret_cast<int16_t*>(dst);
        uint16_t acc = static_cast<uint16_t>(in[0]);
        out[0] = static_cast<int16_t>(acc);
        for (size_t i = 1; i < n; ++i) {
            acc = static_cast<uint16_t>(acc + static_cast<uint16_t>(in[i]));
            out[i] = static_cast<int16_t>(acc);
        }
        return;
    }
    if (blocksize == 0) return;
    uint8_t acc = src[0];
    dst[0] = acc;
    for (size_t i = 1; i < blocksize; ++i) {
        acc = static_cast<uint8_t>(acc + src[i]);
        dst[i] = acc;
    }
}

void trunc_prec_f32_simd128(size_t blocksize, uint8_t prec_bits, const uint8_t* src, uint8_t* dst) {
    const uint32_t drop = (prec_bits < 23) ? static_cast<uint32_t>(23 - prec_bits) : 0u;
    const uint32_t mask = ~((1u << drop) - 1u);
    const v128_t vmask = wasm_i32x4_splat(static_cast<int32_t>(mask));
    const size_t n = blocksize / 4;
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t v = wasm_v128_load(src + i * 4);
        wasm_v128_store(dst + i * 4, wasm_v128_and(v, vmask));
    }
    for (; i < n; ++i) {
        uint32_t u = 0;
        memcpy(&u, src + i * 4, 4);
        u &= mask;
        memcpy(dst + i * 4, &u, 4);
    }
}

void quantize_f32_to_i32_sat(const float* src, int32_t* dst, size_t count, float scale) {
    const v128_t vscale = wasm_f32x4_splat(scale);
    size_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t vf = wasm_v128_load(src + i);
        v128_t scaled = wasm_f32x4_mul(vf, vscale);
        // Emits Wasm 2.0 `i32x4.trunc_sat_f32x4_s` (non-trapping saturating SIMD float-to-int!)
        v128_t qi = wasm_i32x4_trunc_sat_f32x4(scaled);
        wasm_v128_store(dst + i, qi);
    }
    // Tail uses scalar saturating float-to-int (`i32.trunc_sat_f32_s` under -mnontrapping-fptoint)
    for (; i < count; ++i) {
        float scaled = src[i] * scale;
        dst[i] = static_cast<int32_t>(scaled);
    }
}

} // namespace blosc2
