#include "blake2bp.hpp"
#include <wasm_simd128.h>
#include <string.h>

static const uint64_t BLAKE2B_IV[8] = {
    0x6a09e667f3bcc908ULL, 0xbb67ae8584caa73bULL,
    0x3c6ef372fe94f82bULL, 0xa54ff53a5f1d36f1ULL,
    0x510e527fade682d1ULL, 0x9b05688c2b3e6c1fULL,
    0x1f83d9abfb41bd6bULL, 0x5be0cd19137e2179ULL
};

static const uint8_t SIGMA[12][16] = {
    {  0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15 },
    { 14, 10,  4,  8,  9, 15, 13,  6,  1, 12,  0,  2, 11,  7,  5,  3 },
    { 11,  8, 12,  0,  5,  2, 15, 13, 10, 14,  3,  6,  7,  1,  9,  4 },
    {  7,  9,  3,  1, 13, 12, 11, 14,  2,  6,  5, 10,  4,  0, 15,  8 },
    {  9,  0,  5,  7,  2,  4, 10, 15, 14,  1, 11, 12,  6,  8,  3, 13 },
    {  2, 12,  6, 10,  0, 11,  8,  3,  4, 13,  7,  5, 15, 14,  1,  9 },
    { 12,  5,  1, 15, 14, 13,  4, 10,  0,  7,  6,  3,  9,  2,  8, 11 },
    { 13, 11,  7, 14, 12,  1,  3,  9,  5,  0, 15,  4,  8,  6,  2, 10 },
    {  6, 15, 14,  9, 11,  3,  0,  8, 12,  2, 13,  7,  1,  4, 10,  5 },
    { 10,  2,  8,  4,  7,  6,  1,  5, 15, 11,  9, 14,  3, 12, 13,  0 },
    {  0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15 },
    { 14, 10,  4,  8,  9, 15, 13,  6,  1, 12,  0,  2, 11,  7,  5,  3 }
};

static inline uint64_t load_le64(const uint8_t *p) {
    uint64_t v;
    __builtin_memcpy(&v, p, 8);
    return v;
}

static inline void store_le64(uint8_t *p, uint64_t v) {
    __builtin_memcpy(p, &v, 8);
}

static inline uint64_t rotr64(uint64_t x, unsigned n) {
    return (x >> n) | (x << (64 - n));
}

static void blake2b_init_param(
    Blake2bNode *node,
    uint8_t outlen, uint8_t keylen,
    uint8_t fanout, uint8_t depth,
    uint64_t node_offset, uint8_t node_depth, uint8_t inner_length
) {
    __builtin_memset(node, 0, sizeof(*node));
    uint8_t param[64];
    __builtin_memset(param, 0, 64);
    param[0] = outlen;
    param[1] = keylen;
    param[2] = fanout;
    param[3] = depth;
    store_le64(param + 12, node_offset);
    param[16] = node_depth;
    param[17] = inner_length;

    for (int i = 0; i < 8; i++) {
        node->h[i] = BLAKE2B_IV[i] ^ load_le64(param + i * 8);
    }
    node->outlen = outlen;
}

static inline void blake2b_increment_counter(Blake2bNode *node, uint64_t inc) {
    node->t[0] += inc;
    if (node->t[0] < inc) node->t[1] += 1;
}

static void blake2b_compress_scalar(Blake2bNode *node, const uint8_t block[128]) {
    uint64_t m[16];
    uint64_t v[16];
    for (int i = 0; i < 16; i++) m[i] = load_le64(block + i * 8);
    for (int i = 0; i < 8; i++) {
        v[i] = node->h[i];
        v[i + 8] = BLAKE2B_IV[i];
    }
    v[12] ^= node->t[0];
    v[13] ^= node->t[1];
    v[14] ^= node->f[0];
    v[15] ^= node->f[1];

    auto G = [&](int a, int b, int c, int d, uint64_t x, uint64_t y) {
        v[a] = v[a] + v[b] + x;
        v[d] = rotr64(v[d] ^ v[a], 32);
        v[c] = v[c] + v[d];
        v[b] = rotr64(v[b] ^ v[c], 24);
        v[a] = v[a] + v[b] + y;
        v[d] = rotr64(v[d] ^ v[a], 16);
        v[c] = v[c] + v[d];
        v[b] = rotr64(v[b] ^ v[c], 63);
    };

    for (int r = 0; r < 12; r++) {
        const uint8_t *s = SIGMA[r];
        G(0, 4,  8, 12, m[s[ 0]], m[s[ 1]]);
        G(1, 5,  9, 13, m[s[ 2]], m[s[ 3]]);
        G(2, 6, 10, 14, m[s[ 4]], m[s[ 5]]);
        G(3, 7, 11, 15, m[s[ 6]], m[s[ 7]]);
        G(0, 5, 10, 15, m[s[ 8]], m[s[ 9]]);
        G(1, 6, 11, 12, m[s[10]], m[s[11]]);
        G(2, 7,  8, 13, m[s[12]], m[s[13]]);
        G(3, 4,  9, 14, m[s[14]], m[s[15]]);
    }

    for (int i = 0; i < 8; i++) {
        node->h[i] ^= v[i] ^ v[i + 8];
    }
}

struct Vec4x64 {
    v128_t lo; // lanes (leaf0, leaf1)
    v128_t hi; // lanes (leaf2, leaf3)
};

static inline Vec4x64 v_add(Vec4x64 a, Vec4x64 b) {
    return { wasm_i64x2_add(a.lo, b.lo), wasm_i64x2_add(a.hi, b.hi) };
}

static inline Vec4x64 v_xor(Vec4x64 a, Vec4x64 b) {
    return { wasm_v128_xor(a.lo, b.lo), wasm_v128_xor(a.hi, b.hi) };
}

static inline Vec4x64 v_rotr(Vec4x64 x, int n) {
    return {
        wasm_v128_or(wasm_u64x2_shr(x.lo, n), wasm_i64x2_shl(x.lo, 64 - n)),
        wasm_v128_or(wasm_u64x2_shr(x.hi, n), wasm_i64x2_shl(x.hi, 64 - n))
    };
}

// 4-way SIMD128 interleaved BLAKE2b compression across all 4 leaf nodes simultaneously
static void blake2bp_compress_4way(
    Blake2bNode S[4],
    const uint8_t *b0, const uint8_t *b1, const uint8_t *b2, const uint8_t *b3
) {
    Vec4x64 m[16];
    for (int i = 0; i < 16; i++) {
        size_t off = (size_t)i * 8;
        m[i].lo = wasm_i64x2_make((int64_t)load_le64(b0 + off), (int64_t)load_le64(b1 + off));
        m[i].hi = wasm_i64x2_make((int64_t)load_le64(b2 + off), (int64_t)load_le64(b3 + off));
    }

    Vec4x64 v[16];
    for (int i = 0; i < 8; i++) {
        v[i].lo = wasm_i64x2_make((int64_t)S[0].h[i], (int64_t)S[1].h[i]);
        v[i].hi = wasm_i64x2_make((int64_t)S[2].h[i], (int64_t)S[3].h[i]);
        v128_t iv = wasm_i64x2_splat((int64_t)BLAKE2B_IV[i]);
        v[i + 8].lo = iv;
        v[i + 8].hi = iv;
    }

    v[12] = v_xor(v[12], { wasm_i64x2_make((int64_t)S[0].t[0], (int64_t)S[1].t[0]),
                           wasm_i64x2_make((int64_t)S[2].t[0], (int64_t)S[3].t[0]) });
    v[13] = v_xor(v[13], { wasm_i64x2_make((int64_t)S[0].t[1], (int64_t)S[1].t[1]),
                           wasm_i64x2_make((int64_t)S[2].t[1], (int64_t)S[3].t[1]) });
    v[14] = v_xor(v[14], { wasm_i64x2_make((int64_t)S[0].f[0], (int64_t)S[1].f[0]),
                           wasm_i64x2_make((int64_t)S[2].f[0], (int64_t)S[3].f[0]) });
    v[15] = v_xor(v[15], { wasm_i64x2_make((int64_t)S[0].f[1], (int64_t)S[1].f[1]),
                           wasm_i64x2_make((int64_t)S[2].f[1], (int64_t)S[3].f[1]) });

    auto G4 = [&](int a, int b, int c, int d, Vec4x64 x, Vec4x64 y) {
        v[a] = v_add(v_add(v[a], v[b]), x);
        v[d] = v_rotr(v_xor(v[d], v[a]), 32);
        v[c] = v_add(v[c], v[d]);
        v[b] = v_rotr(v_xor(v[b], v[c]), 24);
        v[a] = v_add(v_add(v[a], v[b]), y);
        v[d] = v_rotr(v_xor(v[d], v[a]), 16);
        v[c] = v_add(v[c], v[d]);
        v[b] = v_rotr(v_xor(v[b], v[c]), 63);
    };

    for (int r = 0; r < 12; r++) {
        const uint8_t *s = SIGMA[r];
        G4(0, 4,  8, 12, m[s[ 0]], m[s[ 1]]);
        G4(1, 5,  9, 13, m[s[ 2]], m[s[ 3]]);
        G4(2, 6, 10, 14, m[s[ 4]], m[s[ 5]]);
        G4(3, 7, 11, 15, m[s[ 6]], m[s[ 7]]);
        G4(0, 5, 10, 15, m[s[ 8]], m[s[ 9]]);
        G4(1, 6, 11, 12, m[s[10]], m[s[11]]);
        G4(2, 7,  8, 13, m[s[12]], m[s[13]]);
        G4(3, 4,  9, 14, m[s[14]], m[s[15]]);
    }

    for (int i = 0; i < 8; i++) {
        Vec4x64 res = v_xor(v[i], v[i + 8]);
        S[0].h[i] ^= (uint64_t)wasm_i64x2_extract_lane(res.lo, 0);
        S[1].h[i] ^= (uint64_t)wasm_i64x2_extract_lane(res.lo, 1);
        S[2].h[i] ^= (uint64_t)wasm_i64x2_extract_lane(res.hi, 0);
        S[3].h[i] ^= (uint64_t)wasm_i64x2_extract_lane(res.hi, 1);
    }
}

static void blake2b_node_update(Blake2bNode *node, const uint8_t *in, size_t inlen) {
    if (inlen == 0) return;
    size_t left = node->buflen;
    size_t fill = 128 - left;
    if (inlen > fill) {
        node->buflen = 0;
        __builtin_memcpy(node->buf + left, in, fill);
        blake2b_increment_counter(node, 128);
        blake2b_compress_scalar(node, node->buf);
        in += fill;
        inlen -= fill;
        while (inlen > 128) {
            blake2b_increment_counter(node, 128);
            blake2b_compress_scalar(node, in);
            in += 128;
            inlen -= 128;
        }
    }
    __builtin_memcpy(node->buf + node->buflen, in, inlen);
    node->buflen += inlen;
}

static void blake2b_node_final(Blake2bNode *node, uint8_t *out, int is_last_node) {
    blake2b_increment_counter(node, node->buflen);
    node->f[0] = ~0ULL;
    if (is_last_node) node->f[1] = ~0ULL;
    if (node->buflen < 128) {
        __builtin_memset(node->buf + node->buflen, 0, 128 - node->buflen);
    }
    blake2b_compress_scalar(node, node->buf);
    uint8_t digest[64];
    for (int i = 0; i < 8; i++) store_le64(digest + i * 8, node->h[i]);
    __builtin_memcpy(out, digest, node->outlen);
}

void blake2bp_init(Blake2bpState *ctx, size_t outlen, const uint8_t *key, size_t keylen) {
    __builtin_memset(ctx, 0, sizeof(*ctx));
    ctx->outlen = outlen;
    uint8_t kl = (uint8_t)keylen;
    uint8_t ol = (uint8_t)outlen;

    blake2b_init_param(&ctx->R, ol, kl, 4, 2, 0, 1, 64);
    for (uint64_t i = 0; i < 4; i++) {
        blake2b_init_param(&ctx->S[i], 64, kl, 4, 2, i, 0, 64);
    }

    if (keylen > 0) {
        uint8_t keyblock[128];
        __builtin_memset(keyblock, 0, 128);
        __builtin_memcpy(keyblock, key, keylen);
        for (int i = 0; i < 4; i++) {
            blake2b_node_update(&ctx->S[i], keyblock, 128);
        }
    }
}

void blake2bp_update(Blake2bpState *ctx, const uint8_t *in, size_t inlen) {
    if (inlen == 0) return;

    size_t left = ctx->buflen;
    size_t fill = 512 - left;
    if (left > 0 && inlen > fill) {
        __builtin_memcpy(ctx->buf + left, in, fill);
        for (int i = 0; i < 4; i++) {
            // Flush previous buffered blocks of each leaf if present, or stage in leaf buf
            if (ctx->S[i].buflen == 128) {
                blake2b_increment_counter(&ctx->S[i], 128);
            }
        }
        // If all 4 leaves had 128 buffered bytes (e.g. from key block), compress 4-way first
        if (ctx->S[0].buflen == 128 && ctx->S[1].buflen == 128 &&
            ctx->S[2].buflen == 128 && ctx->S[3].buflen == 128) {
            blake2bp_compress_4way(ctx->S, ctx->S[0].buf, ctx->S[1].buf, ctx->S[2].buf, ctx->S[3].buf);
            for (int i = 0; i < 4; i++) ctx->S[i].buflen = 0;
        }
        for (int i = 0; i < 4; i++) {
            __builtin_memcpy(ctx->S[i].buf, ctx->buf + i * 128, 128);
            ctx->S[i].buflen = 128;
        }
        ctx->buflen = 0;
        in += fill;
        inlen -= fill;
    }

    // Main 512-byte stripe loop: 4-way SIMD parallel compression
    while (inlen > 512) {
        if (ctx->S[0].buflen == 128) {
            for (int i = 0; i < 4; i++) blake2b_increment_counter(&ctx->S[i], 128);
            blake2bp_compress_4way(ctx->S, ctx->S[0].buf, ctx->S[1].buf, ctx->S[2].buf, ctx->S[3].buf);
            for (int i = 0; i < 4; i++) ctx->S[i].buflen = 0;
        }
        for (int i = 0; i < 4; i++) {
            __builtin_memcpy(ctx->S[i].buf, in + i * 128, 128);
            ctx->S[i].buflen = 128;
        }
        in += 512;
        inlen -= 512;
    }

    if (ctx->buflen + inlen > 512) {
        // Should not exceed 512 here because inlen <= 512 and left == 0 if we entered above
        size_t f2 = 512 - ctx->buflen;
        __builtin_memcpy(ctx->buf + ctx->buflen, in, f2);
        if (ctx->S[0].buflen == 128) {
            for (int i = 0; i < 4; i++) blake2b_increment_counter(&ctx->S[i], 128);
            blake2bp_compress_4way(ctx->S, ctx->S[0].buf, ctx->S[1].buf, ctx->S[2].buf, ctx->S[3].buf);
            for (int i = 0; i < 4; i++) ctx->S[i].buflen = 0;
        }
        for (int i = 0; i < 4; i++) {
            __builtin_memcpy(ctx->S[i].buf, ctx->buf + i * 128, 128);
            ctx->S[i].buflen = 128;
        }
        ctx->buflen = 0;
        in += f2;
        inlen -= f2;
    }

    __builtin_memcpy(ctx->buf + ctx->buflen, in, inlen);
    ctx->buflen += inlen;
}

void blake2bp_final(Blake2bpState *ctx, uint8_t *out, size_t outlen) {
    // Flush remaining staged bytes in ctx->buf[0..ctx->buflen) into leaves 0..3
    for (size_t off = 0, leaf = 0; off < ctx->buflen; off += 128, leaf = (leaf + 1) & 3) {
        size_t chunk = ctx->buflen - off;
        if (chunk > 128) chunk = 128;
        blake2b_node_update(&ctx->S[leaf], ctx->buf + off, chunk);
    }

    uint8_t leaf_hashes[256];
    for (int i = 0; i < 4; i++) {
        blake2b_node_final(&ctx->S[i], leaf_hashes + i * 64, i == 3 ? 1 : 0);
    }
    blake2b_node_update(&ctx->R, leaf_hashes, 256);
    uint8_t root_out[64];
    blake2b_node_final(&ctx->R, root_out, 1);
    __builtin_memcpy(out, root_out, outlen);
}

void blake2bp_scalar_hash(uint8_t *out, size_t outlen, const uint8_t *in, size_t inlen, const uint8_t *key, size_t keylen) {
    Blake2bNode S[4], R;
    blake2b_init_param(&R, (uint8_t)outlen, (uint8_t)keylen, 4, 2, 0, 1, 64);
    for (uint64_t i = 0; i < 4; i++) {
        blake2b_init_param(&S[i], 64, (uint8_t)keylen, 4, 2, i, 0, 64);
    }
    if (keylen > 0) {
        uint8_t keyblock[128];
        __builtin_memset(keyblock, 0, 128);
        __builtin_memcpy(keyblock, key, keylen);
        for (int i = 0; i < 4; i++) blake2b_node_update(&S[i], keyblock, 128);
    }
    for (size_t off = 0, leaf = 0; off < inlen; off += 128, leaf = (leaf + 1) & 3) {
        size_t chunk = inlen - off;
        if (chunk > 128) chunk = 128;
        blake2b_node_update(&S[leaf], in + off, chunk);
    }
    uint8_t leaf_hashes[256];
    for (int i = 0; i < 4; i++) {
        blake2b_node_final(&S[i], leaf_hashes + i * 64, i == 3 ? 1 : 0);
    }
    blake2b_node_update(&R, leaf_hashes, 256);
    uint8_t root_out[64];
    blake2b_node_final(&R, root_out, 1);
    __builtin_memcpy(out, root_out, outlen);
}
