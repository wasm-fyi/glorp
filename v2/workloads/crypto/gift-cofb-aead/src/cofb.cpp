#include "gift128.hpp"

// Combined Feedback (COFB) mode primitives over 128-bit state and 64-bit mask L.

static inline void pad_block(const uint8_t* in, size_t len, uint8_t out[16]) {
    __builtin_memset(out, 0, 16);
    if (len > 0) {
        __builtin_memcpy(out, in, len);
    }
    if (len < 16) {
        out[len] = 0x80;
    }
}

// G(Y) = (Y2, Y3, Y4, Y1 <<< 1) where Y is 4x32-bit big-endian words
// Vectorized via i8x16.swizzle + u32x4 shift/or on lane 3
static inline void cofb_g(const uint8_t y[16], uint8_t gy[16]) {
    // Load Y as 4 bytes-per-word; Y0..Y3 are bytes [0..3], [4..7], [8..11], [12..15]
    uint32_t y0 = ((uint32_t)y[0] << 24) | ((uint32_t)y[1] << 16) | ((uint32_t)y[2] << 8) | y[3];
    uint32_t rot = (y0 << 1) | (y0 >> 31);

    // Shift left by 4 bytes using wasm_i8x16_swizzle
    v128_t vy = wasm_v128_load(y);
    static const v128_t ROT4_IDX = wasm_i8x16_const(
        4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, -1, -1, -1, -1
    );
    v128_t shifted = wasm_i8x16_swizzle(vy, ROT4_IDX);
    wasm_v128_store(gy, shifted);

    gy[12] = (uint8_t)(rot >> 24);
    gy[13] = (uint8_t)(rot >> 16);
    gy[14] = (uint8_t)(rot >> 8);
    gy[15] = (uint8_t)rot;
}

static inline void xor_block(uint8_t dst[16], const uint8_t a[16], const uint8_t b[16]) {
    v128_t va = wasm_v128_load(a);
    v128_t vb = wasm_v128_load(b);
    wasm_v128_store(dst, wasm_v128_xor(va, vb));
}

static inline void xor_half_l(uint8_t y[16], const uint8_t l[8]) {
    for (int i = 0; i < 8; i++) {
        y[i] ^= l[i];
    }
}

static inline void double_half_block(uint8_t d[8], const uint8_t s[8]) {
    uint8_t msb = (s[0] >> 7) & 1u;
    for (int i = 0; i < 7; i++) {
        d[i] = (uint8_t)((s[i] << 1) | (s[i + 1] >> 7));
    }
    d[7] = (uint8_t)((s[7] << 1) ^ (msb ? 0x1bu : 0u));
}

static inline void triple_half_block(uint8_t d[8], const uint8_t s[8]) {
    uint8_t dbl[8];
    double_half_block(dbl, s);
    for (int i = 0; i < 8; i++) {
        d[i] = dbl[i] ^ s[i];
    }
}

static inline void pho1(uint8_t y[16], const uint8_t m[16], uint8_t x[16], size_t nbytes) {
    uint8_t gy[16];
    cofb_g(y, gy);
    for (size_t i = 0; i < nbytes; i++) {
        x[i] = y[i] ^ m[i];
    }
    xor_block(y, gy, m);
}

static inline void phop1(uint8_t y[16], const uint8_t c[16], uint8_t m[16], size_t nbytes) {
    uint8_t gy[16];
    cofb_g(y, gy);
    uint8_t padded[16];
    __builtin_memset(padded, 0, 16);
    for (size_t i = 0; i < nbytes; i++) {
        m[i] = y[i] ^ c[i];
        padded[i] = m[i];
    }
    if (nbytes < 16) {
        padded[nbytes] = 0x80;
    }
    xor_block(y, gy, padded);
}

static void cofb_process_ad(
    const Gift128Key* ks,
    const uint8_t nonce[16],
    const uint8_t* ad, size_t ad_len,
    bool empty_pt,
    uint8_t y[16],
    uint8_t offset[8]
) {
    uint8_t x[16];
    gift128_encrypt_block(ks, nonce, y);
    __builtin_memcpy(offset, y, 8);

    size_t off = 0;
    while (ad_len - off > 16) {
        double_half_block(offset, offset);
        uint8_t gy[16];
        cofb_g(y, gy);
        xor_block(x, gy, ad + off);
        xor_half_l(x, offset);
        gift128_encrypt_block(ks, x, y);
        off += 16;
    }

    size_t rem = ad_len - off;
    uint8_t padded[16];
    pad_block(ad + off, rem, padded);

    if (rem == 16 && ad_len > 0) {
        triple_half_block(offset, offset);
    } else {
        double_half_block(offset, offset);
    }
    if (empty_pt) {
        double_half_block(offset, offset);
    }

    uint8_t gy[16];
    cofb_g(y, gy);
    xor_block(x, gy, padded);
    xor_half_l(x, offset);
    gift128_encrypt_block(ks, x, y);
}

void gift_cofb_encrypt(
    const uint8_t key[16],
    const uint8_t nonce[16],
    const uint8_t* ad, size_t ad_len,
    const uint8_t* pt, size_t pt_len,
    uint8_t* ct,
    uint8_t tag[16]
) {
    Gift128Key ks;
    gift128_init_key(&ks, key);

    uint8_t y[16];
    uint8_t offset[8];
    cofb_process_ad(&ks, nonce, ad, ad_len, pt_len == 0, y, offset);

    if (pt_len > 0) {
        size_t off = 0;
        uint8_t x[16];
        while (pt_len - off > 16) {
            double_half_block(offset, offset);
            pho1(y, pt + off, ct + off, 16);
            __builtin_memcpy(x, y, 16);
            xor_half_l(x, offset);
            gift128_encrypt_block(&ks, x, y);
            off += 16;
        }
        size_t rem = pt_len - off;
        uint8_t padded[16];
        pad_block(pt + off, rem, padded);
        if (rem == 16) {
            triple_half_block(offset, offset);
        } else {
            double_half_block(offset, offset);
        }
        uint8_t cblk[16];
        pho1(y, padded, cblk, 16);
        __builtin_memcpy(ct + off, cblk, rem);
        __builtin_memcpy(x, y, 16);
        xor_half_l(x, offset);
        gift128_encrypt_block(&ks, x, y);
    }

    __builtin_memcpy(tag, y, 16);
}

bool gift_cofb_decrypt(
    const uint8_t key[16],
    const uint8_t nonce[16],
    const uint8_t* ad, size_t ad_len,
    const uint8_t* ct, size_t ct_len,
    const uint8_t tag[16],
    uint8_t* pt
) {
    Gift128Key ks;
    gift128_init_key(&ks, key);

    uint8_t y[16];
    uint8_t offset[8];
    cofb_process_ad(&ks, nonce, ad, ad_len, ct_len == 0, y, offset);

    if (ct_len > 0) {
        size_t off = 0;
        uint8_t x[16];
        while (ct_len - off > 16) {
            double_half_block(offset, offset);
            uint8_t mblk[16];
            phop1(y, ct + off, mblk, 16);
            __builtin_memcpy(pt + off, mblk, 16);
            __builtin_memcpy(x, y, 16);
            xor_half_l(x, offset);
            gift128_encrypt_block(&ks, x, y);
            off += 16;
        }
        size_t rem = ct_len - off;
        if (rem == 16) {
            triple_half_block(offset, offset);
        } else {
            double_half_block(offset, offset);
        }
        uint8_t mblk[16];
        phop1(y, ct + off, mblk, rem);
        __builtin_memcpy(pt + off, mblk, rem);
        __builtin_memcpy(x, y, 16);
        xor_half_l(x, offset);
        gift128_encrypt_block(&ks, x, y);
    }

    uint8_t diff = 0;
    for (int i = 0; i < 16; i++) {
        diff |= (uint8_t)(y[i] ^ tag[i]);
    }
    if (diff != 0) {
        __builtin_memset(pt, 0, ct_len);
        return false;
    }
    return true;
}
