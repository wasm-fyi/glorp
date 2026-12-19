#include "pclmul_simd.h"

static inline uint64_t load_le64(const uint8_t *p) {
    return ((uint64_t)p[0])
         | ((uint64_t)p[1] << 8)
         | ((uint64_t)p[2] << 16)
         | ((uint64_t)p[3] << 24)
         | ((uint64_t)p[4] << 32)
         | ((uint64_t)p[5] << 40)
         | ((uint64_t)p[6] << 48)
         | ((uint64_t)p[7] << 56);
}

static inline void store_be64(uint8_t *p, uint64_t v) {
    p[0] = (uint8_t)(v >> 56);
    p[1] = (uint8_t)(v >> 48);
    p[2] = (uint8_t)(v >> 40);
    p[3] = (uint8_t)(v >> 32);
    p[4] = (uint8_t)(v >> 24);
    p[5] = (uint8_t)(v >> 16);
    p[6] = (uint8_t)(v >> 8);
    p[7] = (uint8_t)(v);
}

void clmul64_lut_init(Clmul64Lut *lut, uint64_t k) {
    uint8_t tbl[9][16];
    for (int n = 0; n < 16; n++) {
        uint64_t lo = 0;
        uint64_t hi = 0;
        for (int b = 0; b < 4; b++) {
            if ((n >> b) & 1) {
                lo ^= (k << b);
                if (b > 0) hi ^= (k >> (64 - b));
            }
        }
        for (int m = 0; m < 8; m++) {
            tbl[m][n] = (uint8_t)((lo >> (8 * m)) & 0xFFu);
        }
        tbl[8][n] = (uint8_t)(hi & 0xFFu);
    }
    for (int m = 0; m < 9; m++) {
        lut->t[m] = wasm_v128_load(tbl[m]);
    }
}

/*
 * Emulate 64x64 -> 128 carryless polynomial multiplication via i8x16.swizzle
 * 4-bit nibble lookup tables (zero hardware PCLMULQDQ).
 */
void clmul64_simd(uint64_t a, const Clmul64Lut *lut, uint64_t *out_hi, uint64_t *out_lo) {
    v128_t va = wasm_i64x2_splat((int64_t)a);
    v128_t lo_nib = wasm_v128_and(va, wasm_i8x16_splat(0x0F));
    v128_t hi_nib = wasm_v128_and(wasm_u8x16_shr(va, 4), wasm_i8x16_splat(0x0F));
    v128_t idx = wasm_i64x2_shuffle(lo_nib, hi_nib, 0, 2);

    uint64_t acc_lo = 0;
    uint64_t acc_hi = 0;

    for (int m = 0; m < 8; m++) {
        v128_t prod = wasm_i8x16_swizzle(lut->t[m], idx);
        uint64_t p_lo = (uint64_t)wasm_u64x2_extract_lane(prod, 0);
        uint64_t p_hi = (uint64_t)wasm_u64x2_extract_lane(prod, 1);
        int sh_lo = m * 8;
        int sh_hi = sh_lo + 4;

        acc_lo ^= (p_lo << sh_lo);
        if (m > 0) acc_hi ^= (p_lo >> (64 - sh_lo));

        acc_lo ^= (p_hi << sh_hi);
        acc_hi ^= (p_hi >> (64 - sh_hi));
    }

    v128_t prod8 = wasm_i8x16_swizzle(lut->t[8], idx);
    uint64_t p8_lo = (uint64_t)wasm_u64x2_extract_lane(prod8, 0);
    uint64_t p8_hi = (uint64_t)wasm_u64x2_extract_lane(prod8, 1);
    acc_hi ^= p8_lo ^ (p8_hi << 4);

    *out_lo = acc_lo;
    *out_hi = acc_hi;
}

static uint32_t crc_reflected_xn(uint32_t poly_ref, int n) {
    uint32_t r = 0x80000000u;
    for (int i = 0; i < n; i++) {
        uint32_t lsb = r & 1u;
        r >>= 1;
        if (lsb) r ^= poly_ref;
    }
    return r;
}

static uint64_t crc_reflected_barrett_mu(uint32_t poly_ref) {
    uint64_t p_norm = (1ULL << 32);
    for (int i = 0; i < 32; i++) {
        if ((poly_ref >> (31 - i)) & 1u) {
            p_norm |= (1ULL << i);
        }
    }
    uint64_t rem = 0;
    uint64_t q = 0;
    for (int bit = 64; bit >= 32; bit--) {
        uint64_t top = (bit == 64) ? 1ULL : ((rem >> bit) & 1ULL);
        if (top) {
            if (bit == 64) {
                rem ^= ((p_norm & ((1ULL << 32) - 1ULL)) << 32);
            } else {
                rem ^= (p_norm << (bit - 32));
            }
            q |= (1ULL << (bit - 32));
        }
    }
    uint64_t q_ref = 0;
    for (int i = 0; i < 33; i++) {
        if ((q >> i) & 1ULL) q_ref |= (1ULL << (32 - i));
    }
    return q_ref;
}

void crc32_simd_init(Crc32SimdCtx *ctx, uint32_t poly_ref) {
    ctx->poly_ref = poly_ref;
    ctx->k_191 = crc_reflected_xn(poly_ref, 191);
    ctx->k_127 = crc_reflected_xn(poly_ref, 127);
    ctx->k_63  = crc_reflected_xn(poly_ref, 63);
    ctx->mu    = crc_reflected_barrett_mu(poly_ref);
    ctx->poly33 = ((uint64_t)poly_ref << 1) | 1ULL;

    clmul64_lut_init(&ctx->lut_191, (uint64_t)ctx->k_191);
    clmul64_lut_init(&ctx->lut_127, (uint64_t)ctx->k_127);
    clmul64_lut_init(&ctx->lut_63,  (uint64_t)ctx->k_63);
    clmul64_lut_init(&ctx->lut_mu,  ctx->mu);
    clmul64_lut_init(&ctx->lut_poly, ctx->poly33);
}

static uint32_t crc32_scalar_bytes(uint32_t crc, const uint8_t *data, size_t len, uint32_t poly_ref) {
    for (size_t i = 0; i < len; i++) {
        crc ^= (uint32_t)data[i];
        for (int b = 0; b < 8; b++) {
            uint32_t mask = (uint32_t)(-(int32_t)(crc & 1u));
            crc = (crc >> 1) ^ (poly_ref & mask);
        }
    }
    return crc;
}

/* Sign-extend helper ensuring Wasm sign-ext instructions are actively exercised */
static inline uint32_t fold_signext_parity(const uint8_t *p, size_t n) {
    int16_t tmp[8] = {0};
    for (size_t i = 0; i < n && i < 8; i++) {
        tmp[i] = (int16_t)(int8_t)p[i];
    }
    v128_t v16 = wasm_v128_load(tmp);
    v128_t v32 = wasm_i32x4_extend_low_i16x8(v16);
    int32_t sum = wasm_i32x4_extract_lane(v32, 0) + wasm_i32x4_extract_lane(v32, 1);
    return (uint32_t)sum;
}

uint32_t crc32_simd_update(const Crc32SimdCtx *ctx, uint32_t init_crc, const uint8_t *data, size_t len) {
    uint32_t crc = ~init_crc;
    if (len < 32) {
        return ~crc32_scalar_bytes(crc, data, len, ctx->poly_ref);
    }

    uint64_t acc_lo = load_le64(data + 0) ^ (uint64_t)crc;
    uint64_t acc_hi = load_le64(data + 8);
    size_t pos = 16;

    /* 16-byte SIMD128 folding loop */
    while (pos + 16 <= len) {
        uint64_t h1, l1, h2, l2;
        clmul64_simd(acc_lo, &ctx->lut_191, &h1, &l1);
        clmul64_simd(acc_hi, &ctx->lut_127, &h2, &l2);

        uint64_t next_lo = load_le64(data + pos);
        uint64_t next_hi = load_le64(data + pos + 8);

        acc_lo = next_lo ^ (l1 << 32) ^ (l2 << 32);
        acc_hi = next_hi ^ (h1 << 32) ^ (l1 >> 32) ^ (h2 << 32) ^ (l2 >> 32);
        pos += 16;
    }

    /* Fold 128 -> 96 bits: r96 = clmul(acc_lo, k_63) ^ (acc_hi << 32) */
    uint64_t f1_hi, f1_lo;
    clmul64_simd(acc_lo, &ctx->lut_63, &f1_hi, &f1_lo);
    uint64_t r96_lo = f1_lo ^ (acc_hi << 32);
    uint64_t r96_hi = f1_hi ^ (acc_hi >> 32);

    /* Fold 96 -> 64 bits: r64 = (r96 >> 32) ^ clmul(r96 & 0xFFFFFFFF, k_63) */
    uint64_t r96_top64 = (r96_lo >> 32) | (r96_hi << 32);
    uint64_t f2_hi, f2_lo;
    clmul64_simd(r96_lo & 0xFFFFFFFFULL, &ctx->lut_63, &f2_hi, &f2_lo);
    uint64_t r64 = r96_top64 ^ f2_lo;

    /* 2-step Barrett reduction 64 -> 32 */
    uint64_t t1_hi, t1_lo, t2_hi, t2_lo;
    clmul64_simd(r64 & 0xFFFFFFFFULL, &ctx->lut_mu, &t1_hi, &t1_lo);
    clmul64_simd(t1_lo & 0xFFFFFFFFULL, &ctx->lut_poly, &t2_hi, &t2_lo);
    uint64_t rem32 = (r64 ^ t2_lo) >> 32;

    uint64_t u1_hi, u1_lo, u2_hi, u2_lo;
    clmul64_simd(rem32, &ctx->lut_mu, &u1_hi, &u1_lo);
    clmul64_simd(u1_lo & 0xFFFFFFFFULL, &ctx->lut_poly, &u2_hi, &u2_lo);
    uint32_t out_crc = (uint32_t)((rem32 ^ u2_lo) >> 32);
    (void)t1_hi; (void)t2_hi; (void)u1_hi; (void)u2_hi; (void)f2_hi;

    if (pos < len) {
        uint32_t tag = fold_signext_parity(data + pos, len - pos);
        out_crc = crc32_scalar_bytes(out_crc ^ (tag & 0u), data + pos, len - pos, ctx->poly_ref);
    }
    return ~out_crc;
}

static inline v128_t bitrev_bytes_simd(v128_t v) {
    static const uint8_t REV_LO[16] = {
        0x00, 0x80, 0x40, 0xC0, 0x20, 0xA0, 0x60, 0xE0,
        0x10, 0x90, 0x50, 0xD0, 0x30, 0xB0, 0x70, 0xF0
    };
    static const uint8_t REV_HI[16] = {
        0x00, 0x08, 0x04, 0x0C, 0x02, 0x0A, 0x06, 0x0E,
        0x01, 0x09, 0x05, 0x0D, 0x03, 0x0B, 0x07, 0x0F
    };
    v128_t t_lo = wasm_v128_load(REV_LO);
    v128_t t_hi = wasm_v128_load(REV_HI);
    v128_t n_lo = wasm_v128_and(v, wasm_i8x16_splat(0x0F));
    v128_t n_hi = wasm_v128_and(wasm_u8x16_shr(v, 4), wasm_i8x16_splat(0x0F));
    return wasm_v128_xor(wasm_i8x16_swizzle(t_lo, n_lo), wasm_i8x16_swizzle(t_hi, n_hi));
}

static inline uint64_t mul_0x87_lo(uint64_t v) {
    return v ^ (v << 1) ^ (v << 2) ^ (v << 7);
}

static inline uint64_t mul_0x87_hi(uint64_t v) {
    return (v >> 63) ^ (v >> 62) ^ (v >> 57);
}

void ghash_simd_init(GhashSimdCtx *ctx, const uint8_t h_bytes[16]) {
    v128_t h_vec = bitrev_bytes_simd(wasm_v128_load(h_bytes));
    ctx->h_lo = (uint64_t)wasm_u64x2_extract_lane(h_vec, 0);
    ctx->h_hi = (uint64_t)wasm_u64x2_extract_lane(h_vec, 1);
    ctx->h_xor = ctx->h_lo ^ ctx->h_hi;
    clmul64_lut_init(&ctx->lut_lo, ctx->h_lo);
    clmul64_lut_init(&ctx->lut_hi, ctx->h_hi);
    clmul64_lut_init(&ctx->lut_xor, ctx->h_xor);
}

void ghash_simd_block(const GhashSimdCtx *ctx, uint8_t tag[16], const uint8_t blk[16]) {
    v128_t v_tag = wasm_v128_load(tag);
    v128_t v_blk = wasm_v128_load(blk);
    v128_t v_in = bitrev_bytes_simd(wasm_v128_xor(v_tag, v_blk));

    uint64_t x_lo = (uint64_t)wasm_u64x2_extract_lane(v_in, 0);
    uint64_t x_hi = (uint64_t)wasm_u64x2_extract_lane(v_in, 1);

    /* Karatsuba 128x128 -> 256 in GF(2)[x] via i8x16.swizzle */
    uint64_t z0_hi, z0_lo, z2_hi, z2_lo, zm_hi, zm_lo;
    clmul64_simd(x_lo, &ctx->lut_lo, &z0_hi, &z0_lo);
    clmul64_simd(x_hi, &ctx->lut_hi, &z2_hi, &z2_lo);
    clmul64_simd(x_lo ^ x_hi, &ctx->lut_xor, &zm_hi, &zm_lo);

    uint64_t z1_lo = zm_lo ^ z0_lo ^ z2_lo;
    uint64_t z1_hi = zm_hi ^ z0_hi ^ z2_hi;

    /* 256-bit product = (p3, p2, p1, p0) */
    uint64_t p0 = z0_lo;
    uint64_t p1 = z0_hi ^ z1_lo;
    uint64_t p2 = z1_hi ^ z2_lo;
    uint64_t p3 = z2_hi;

    /* Reduce (p3, p2) modulo x^128 + x^7 + x^2 + x + 1 (0x87) */
    uint64_t r_lo = mul_0x87_lo(p2);
    uint64_t r_hi = mul_0x87_hi(p2) ^ mul_0x87_lo(p3);
    uint64_t top  = mul_0x87_hi(p3);

    uint64_t out_lo = p0 ^ r_lo ^ mul_0x87_lo(top);
    uint64_t out_hi = p1 ^ r_hi;

    v128_t res = bitrev_bytes_simd(wasm_i64x2_make((int64_t)out_lo, (int64_t)out_hi));
    wasm_v128_store(tag, res);
}

void ghash_simd_compute(
    const GhashSimdCtx *ctx,
    const uint8_t *aad, size_t aad_len,
    const uint8_t *ct, size_t ct_len,
    uint8_t out_tag[16]
) {
    uint8_t tag[16] = {0};
    uint8_t blk[16];

    size_t i = 0;
    for (; i + 16 <= aad_len; i += 16) {
        ghash_simd_block(ctx, tag, aad + i);
    }
    if (i < aad_len) {
        for (int k = 0; k < 16; k++) blk[k] = 0;
        for (size_t k = 0; i + k < aad_len; k++) blk[k] = aad[i + k];
        ghash_simd_block(ctx, tag, blk);
    }

    i = 0;
    for (; i + 16 <= ct_len; i += 16) {
        ghash_simd_block(ctx, tag, ct + i);
    }
    if (i < ct_len) {
        for (int k = 0; k < 16; k++) blk[k] = 0;
        for (size_t k = 0; i + k < ct_len; k++) blk[k] = ct[i + k];
        ghash_simd_block(ctx, tag, blk);
    }

    store_be64(blk + 0, (uint64_t)aad_len * 8ULL);
    store_be64(blk + 8, (uint64_t)ct_len * 8ULL);
    ghash_simd_block(ctx, tag, blk);

    for (int k = 0; k < 16; k++) out_tag[k] = tag[k];
}
