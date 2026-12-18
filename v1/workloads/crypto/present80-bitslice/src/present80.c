#include "present80.h"

static const uint8_t PRESENT_SBOX[16] = {
    0xC, 0x5, 0x6, 0xB, 0x9, 0x0, 0xA, 0xD,
    0x3, 0xE, 0xF, 0x8, 0x4, 0x7, 0x1, 0x2
};

static const uint8_t PRESENT_INV_SBOX[16] = {
    0x5, 0xE, 0xF, 0x8, 0xC, 0x1, 0x2, 0xD,
    0xB, 0x4, 0x6, 0x3, 0x0, 0x7, 0x9, 0xA
};

void present80_init(present80_ctx_t *ctx, uint64_t key_hi, uint16_t key_lo) {
    uint64_t hi = key_hi;
    uint16_t lo = key_lo;

    for (uint32_t r = 1; r <= 31; r++) {
        ctx->rk[r - 1] = hi;

        /* 80-bit left rotation by 61 bits (right rotation by 19 bits) */
        uint64_t new_hi = ((((hi & 0x7ULL) << 16) | (uint64_t)lo) << 45) | (hi >> 19);
        uint16_t new_lo = (uint16_t)((hi >> 3) & 0xFFFFULL);

        /* Top 4 bits through S-box */
        uint8_t top = PRESENT_SBOX[(uint32_t)(new_hi >> 60) & 0xFU];
        new_hi = (new_hi & 0x0FFFFFFFFFFFFFFFULL) | ((uint64_t)top << 60);

        /* XOR 5-bit round counter into bits k19..k15 */
        new_hi ^= (uint64_t)(r >> 1);
        new_lo ^= (uint16_t)((r & 1U) << 15);

        hi = new_hi;
        lo = new_lo;
    }
    ctx->rk[31] = hi;
}

static inline uint64_t sbox_layer(uint64_t state) {
    uint64_t out = 0;
    for (int i = 0; i < 16; i++) {
        uint8_t nib = (uint8_t)((state >> (i * 4)) & 0xFULL);
        out |= ((uint64_t)PRESENT_SBOX[nib]) << (i * 4);
    }
    return out;
}

static inline uint64_t inv_sbox_layer(uint64_t state) {
    uint64_t out = 0;
    for (int i = 0; i < 16; i++) {
        uint8_t nib = (uint8_t)((state >> (i * 4)) & 0xFULL);
        out |= ((uint64_t)PRESENT_INV_SBOX[nib]) << (i * 4);
    }
    return out;
}

static inline uint64_t p_layer(uint64_t state) {
    uint64_t out = state & (1ULL << 63);
    for (int i = 0; i < 63; i++) {
        if ((state >> i) & 1ULL) {
            out |= 1ULL << ((i * 16) % 63);
        }
    }
    return out;
}

static inline uint64_t inv_p_layer(uint64_t state) {
    uint64_t out = state & (1ULL << 63);
    for (int i = 0; i < 63; i++) {
        if ((state >> i) & 1ULL) {
            out |= 1ULL << ((i * 4) % 63);
        }
    }
    return out;
}

uint64_t present80_encrypt_block(const present80_ctx_t *ctx, uint64_t state) {
    for (int r = 0; r < 31; r++) {
        state ^= ctx->rk[r];
        state = sbox_layer(state);
        state = p_layer(state);
    }
    return state ^ ctx->rk[31];
}

uint64_t present80_decrypt_block(const present80_ctx_t *ctx, uint64_t state) {
    state ^= ctx->rk[31];
    for (int r = 30; r >= 0; r--) {
        state = inv_p_layer(state);
        state = inv_sbox_layer(state);
        state ^= ctx->rk[r];
    }
    return state;
}

static void transpose_64x64(const uint64_t in[64], uint64_t out[64]) {
    for (int j = 0; j < 64; j++) {
        out[j] = 0;
    }
    for (int i = 0; i < 64; i++) {
        uint64_t v = in[i];
        uint64_t mask = 1ULL << i;
        for (int b = 0; b < 64; b++) {
            if ((v >> b) & 1ULL) {
                out[b] |= mask;
            }
        }
    }
}

void present80_encrypt_bitslice64(const present80_ctx_t *ctx,
                                  const uint64_t in[64],
                                  uint64_t out[64]) {
    uint64_t planes[64];
    uint64_t next_planes[64];
    transpose_64x64(in, planes);

    for (int r = 0; r < 31; r++) {
        uint64_t rk = ctx->rk[r];
        for (int b = 0; b < 64; b++) {
            if ((rk >> b) & 1ULL) {
                planes[b] = ~planes[b];
            }
        }

        /* Apply 4-bit PRESENT S-box in ANF across 64 blocks in parallel,
         * writing directly into pLayer-permuted bit-plane destinations. */
        for (int nib = 0; nib < 16; nib++) {
            int base = nib * 4;
            uint64_t x0 = planes[base + 0];
            uint64_t x1 = planes[base + 1];
            uint64_t x2 = planes[base + 2];
            uint64_t x3 = planes[base + 3];

            uint64_t x01 = x0 & x1;
            uint64_t x02 = x0 & x2;
            uint64_t x12 = x1 & x2;
            uint64_t x03 = x0 & x3;
            uint64_t x13 = x1 & x3;
            uint64_t x23 = x2 & x3;
            uint64_t x012 = x01 & x2;
            uint64_t x013 = x01 & x3;
            uint64_t x023 = x02 & x3;

            uint64_t y0 = x0 ^ x2 ^ x12 ^ x3;
            uint64_t y1 = x1 ^ x012 ^ x3 ^ x13 ^ x013 ^ x23 ^ x023;
            uint64_t y2 = (~0ULL) ^ x01 ^ x2 ^ x3 ^ x03 ^ x13 ^ x013 ^ x023;
            uint64_t y3 = (~0ULL) ^ x0 ^ x1 ^ x12 ^ x012 ^ x3 ^ x013 ^ x023;

            int d0 = ((base + 0) * 16) % 63;
            int d1 = ((base + 1) * 16) % 63;
            int d2 = ((base + 2) * 16) % 63;
            int d3 = (base + 3 == 63) ? 63 : (((base + 3) * 16) % 63);

            next_planes[d0] = y0;
            next_planes[d1] = y1;
            next_planes[d2] = y2;
            next_planes[d3] = y3;
        }

        for (int b = 0; b < 64; b++) {
            planes[b] = next_planes[b];
        }
    }

    uint64_t rk31 = ctx->rk[31];
    for (int b = 0; b < 64; b++) {
        if ((rk31 >> b) & 1ULL) {
            planes[b] = ~planes[b];
        }
    }

    transpose_64x64(planes, out);
}
