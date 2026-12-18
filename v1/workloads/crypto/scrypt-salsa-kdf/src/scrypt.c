#include "scrypt.h"
#include "sha256.h"
#include "glorp_shim.h"
#include <string.h>

static inline uint32_t rotl32(uint32_t v, uint32_t n) {
    return (v << n) | (v >> (32U - n));
}

static inline uint32_t load_le32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline void store_le32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16);
    p[3] = (uint8_t)(v >> 24);
}

static void salsa20_8(uint32_t B[16]) {
    uint32_t x[16];
    for (int i = 0; i < 16; i++) {
        x[i] = B[i];
    }

    for (int i = 0; i < 4; i++) {
        /* Column rounds */
        x[ 4] ^= rotl32(x[ 0] + x[12],  7);
        x[ 8] ^= rotl32(x[ 4] + x[ 0],  9);
        x[12] ^= rotl32(x[ 8] + x[ 4], 13);
        x[ 0] ^= rotl32(x[12] + x[ 8], 18);

        x[ 9] ^= rotl32(x[ 5] + x[ 1],  7);
        x[13] ^= rotl32(x[ 9] + x[ 5],  9);
        x[ 1] ^= rotl32(x[13] + x[ 9], 13);
        x[ 5] ^= rotl32(x[ 1] + x[13], 18);

        x[14] ^= rotl32(x[10] + x[ 6],  7);
        x[ 2] ^= rotl32(x[14] + x[10],  9);
        x[ 6] ^= rotl32(x[ 2] + x[14], 13);
        x[10] ^= rotl32(x[ 6] + x[ 2], 18);

        x[ 3] ^= rotl32(x[15] + x[11],  7);
        x[ 7] ^= rotl32(x[ 3] + x[15],  9);
        x[11] ^= rotl32(x[ 7] + x[ 3], 13);
        x[15] ^= rotl32(x[11] + x[ 7], 18);

        /* Row rounds */
        x[ 1] ^= rotl32(x[ 0] + x[ 3],  7);
        x[ 2] ^= rotl32(x[ 1] + x[ 0],  9);
        x[ 3] ^= rotl32(x[ 2] + x[ 1], 13);
        x[ 0] ^= rotl32(x[ 3] + x[ 2], 18);

        x[ 6] ^= rotl32(x[ 5] + x[ 4],  7);
        x[ 7] ^= rotl32(x[ 6] + x[ 5],  9);
        x[ 4] ^= rotl32(x[ 7] + x[ 6], 13);
        x[ 5] ^= rotl32(x[ 4] + x[ 7], 18);

        x[11] ^= rotl32(x[10] + x[ 9],  7);
        x[ 8] ^= rotl32(x[11] + x[10],  9);
        x[ 9] ^= rotl32(x[ 8] + x[11], 13);
        x[10] ^= rotl32(x[ 9] + x[ 8], 18);

        x[12] ^= rotl32(x[15] + x[14],  7);
        x[13] ^= rotl32(x[12] + x[15],  9);
        x[14] ^= rotl32(x[13] + x[12], 13);
        x[15] ^= rotl32(x[14] + x[13], 18);
    }

    for (int i = 0; i < 16; i++) {
        B[i] += x[i];
    }
}

static void blkxor(uint32_t *dest, const uint32_t *src, size_t nwords) {
    for (size_t i = 0; i < nwords; i++) {
        dest[i] ^= src[i];
    }
}

static void blockmix_salsa8(const uint32_t *Bin, uint32_t *Bout, uint32_t *X, uint32_t r) {
    size_t nblocks = (size_t)r * 2U;
    /* X = B[2r - 1] */
    memcpy(X, Bin + (nblocks - 1U) * 16U, 64);

    for (size_t i = 0; i < nblocks; i += 2U) {
        blkxor(X, Bin + i * 16U, 16);
        salsa20_8(X);
        memcpy(Bout + (i / 2U) * 16U, X, 64);

        blkxor(X, Bin + (i + 1U) * 16U, 16);
        salsa20_8(X);
        memcpy(Bout + ((size_t)r + i / 2U) * 16U, X, 64);
    }
}

static void scrypt_romix(uint8_t *B, uint32_t r, uint32_t N,
                         uint32_t *V, uint32_t *XY) {
    size_t words_per_block = (size_t)r * 32U;
    uint32_t *X = XY;
    uint32_t *Y = XY + words_per_block;
    uint32_t scratch[16];

    for (size_t k = 0; k < words_per_block; k++) {
        X[k] = load_le32(B + k * 4U);
    }

    /* 1. Sequential fill of N-entry ROMix lookup table V */
    for (uint32_t i = 0; i < N; i += 2U) {
        memcpy(V + (size_t)i * words_per_block, X, words_per_block * 4U);
        blockmix_salsa8(X, Y, scratch, r);

        memcpy(V + (size_t)(i + 1U) * words_per_block, Y, words_per_block * 4U);
        blockmix_salsa8(Y, X, scratch, r);
    }

    /* 2. Randomised ROMix lookups indexed by Integerify(X) mod N */
    for (uint32_t i = 0; i < N; i += 2U) {
        uint32_t j = X[words_per_block - 16U] & (N - 1U);
        blkxor(X, V + (size_t)j * words_per_block, words_per_block);
        blockmix_salsa8(X, Y, scratch, r);

        j = Y[words_per_block - 16U] & (N - 1U);
        blkxor(Y, V + (size_t)j * words_per_block, words_per_block);
        blockmix_salsa8(Y, X, scratch, r);
    }

    for (size_t k = 0; k < words_per_block; k++) {
        store_le32(B + k * 4U, X[k]);
    }
}

int scrypt_kdf(const uint8_t *passwd, size_t passwd_len,
               const uint8_t *salt, size_t salt_len,
               uint32_t N, uint32_t r, uint32_t p,
               uint8_t *buf, size_t buf_len) {
    if (N < 2 || (N & (N - 1U)) != 0 || r == 0 || p == 0) {
        return -1;
    }

    size_t block_bytes = (size_t)r * 128U;
    size_t b_len = (size_t)p * block_bytes;
    size_t v_bytes = (size_t)N * block_bytes;
    size_t xy_bytes = 2U * block_bytes;

    uint8_t *B = (uint8_t *)glorp_malloc(b_len);
    uint32_t *V = (uint32_t *)glorp_malloc(v_bytes);
    uint32_t *XY = (uint32_t *)glorp_malloc(xy_bytes);
    if (!B || !V || !XY) {
        glorp_free(XY);
        glorp_free(V);
        glorp_free(B);
        return -1;
    }

    pbkdf2_hmac_sha256(passwd, passwd_len, salt, salt_len, 1, B, b_len);

    for (uint32_t i = 0; i < p; i++) {
        scrypt_romix(B + (size_t)i * block_bytes, r, N, V, XY);
    }

    pbkdf2_hmac_sha256(passwd, passwd_len, B, b_len, 1, buf, buf_len);

    glorp_free(XY);
    glorp_free(V);
    glorp_free(B);
    return 0;
}
