#ifndef PCLMUL_SIMD_H
#define PCLMUL_SIMD_H

#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

typedef struct {
    v128_t t[9];
} Clmul64Lut;

void clmul64_lut_init(Clmul64Lut *lut, uint64_t k);
void clmul64_simd(uint64_t a, const Clmul64Lut *lut, uint64_t *out_hi, uint64_t *out_lo);

typedef struct {
    uint32_t poly_ref;
    uint32_t k_191; /* x^191 mod P (for lo64 fold by 128 bits) */
    uint32_t k_127; /* x^127 mod P (for hi64 fold by 128 bits) */
    uint32_t k_63;  /* x^63 mod P  (for 128->96->64 fold) */
    uint64_t mu;    /* reflected Barrett mu = floor(x^64 / P) */
    uint64_t poly33;
    Clmul64Lut lut_191;
    Clmul64Lut lut_127;
    Clmul64Lut lut_63;
    Clmul64Lut lut_mu;
    Clmul64Lut lut_poly;
} Crc32SimdCtx;

void crc32_simd_init(Crc32SimdCtx *ctx, uint32_t poly_ref);
uint32_t crc32_simd_update(const Crc32SimdCtx *ctx, uint32_t init_crc, const uint8_t *data, size_t len);

typedef struct {
    uint64_t h_hi;
    uint64_t h_lo;
    uint64_t h_xor;
    Clmul64Lut lut_hi;
    Clmul64Lut lut_lo;
    Clmul64Lut lut_xor;
} GhashSimdCtx;

void ghash_simd_init(GhashSimdCtx *ctx, const uint8_t h_bytes[16]);
void ghash_simd_block(const GhashSimdCtx *ctx, uint8_t tag[16], const uint8_t blk[16]);
void ghash_simd_compute(
    const GhashSimdCtx *ctx,
    const uint8_t *aad, size_t aad_len,
    const uint8_t *ct, size_t ct_len,
    uint8_t out_tag[16]
);

#endif
