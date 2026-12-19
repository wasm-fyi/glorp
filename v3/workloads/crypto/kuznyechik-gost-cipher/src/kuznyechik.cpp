#include "kuznyechik.hpp"
#include <string.h>

namespace kuz {

static const uint8_t PI[256] = {
    0xFC,0xEE,0xDD,0x11,0xCF,0x6E,0x31,0x16,0xFB,0xC4,0xFA,0xDA,0x23,0xC5,0x04,0x4D,
    0xE9,0x77,0xF0,0xDB,0x93,0x2E,0x99,0xBA,0x17,0x36,0xF1,0xBB,0x14,0xCD,0x5F,0xC1,
    0xF9,0x18,0x65,0x5A,0xE2,0x5C,0xEF,0x21,0x81,0x1C,0x3C,0x42,0x8B,0x01,0x8E,0x4F,
    0x05,0x84,0x02,0xAE,0xE3,0x6A,0x8F,0xA0,0x06,0x0B,0xED,0x98,0x7F,0xD4,0xD3,0x1F,
    0xEB,0x34,0x2C,0x51,0xEA,0xC8,0x48,0xAB,0xF2,0x2A,0x68,0xA2,0xFD,0x3A,0xCE,0xCC,
    0xB5,0x70,0x0E,0x56,0x08,0x0C,0x76,0x12,0xBF,0x72,0x13,0x47,0x9C,0xB7,0x5D,0x87,
    0x15,0xA1,0x96,0x29,0x10,0x7B,0x9A,0xC7,0xF3,0x91,0x78,0x6F,0x9D,0x9E,0xB2,0xB1,
    0x32,0x75,0x19,0x3D,0xFF,0x35,0x8A,0x7E,0x6D,0x54,0xC6,0x80,0xC3,0xBD,0x0D,0x57,
    0xDF,0xF5,0x24,0xA9,0x3E,0xA8,0x43,0xC9,0xD7,0x79,0xD6,0xF6,0x7C,0x22,0xB9,0x03,
    0xE0,0x0F,0xEC,0xDE,0x7A,0x94,0xB0,0xBC,0xDC,0xE8,0x28,0x50,0x4E,0x33,0x0A,0x4A,
    0xA7,0x97,0x60,0x73,0x1E,0x00,0x62,0x44,0x1A,0xB8,0x38,0x82,0x64,0x9F,0x26,0x41,
    0xAD,0x45,0x46,0x92,0x27,0x5E,0x55,0x2F,0x8C,0xA3,0xA5,0x7D,0x69,0xD5,0x95,0x3B,
    0x07,0x58,0xB3,0x40,0x86,0xAC,0x1D,0xF7,0x30,0x37,0x6B,0xE4,0x88,0xD9,0xE7,0x89,
    0xE1,0x1B,0x83,0x49,0x4C,0x3F,0xF8,0xFE,0x8D,0x53,0xAA,0x90,0xCA,0xD8,0x85,0x61,
    0x20,0x71,0x67,0xA4,0x2D,0x2B,0x09,0x5B,0xCB,0x9B,0x25,0xD0,0xBE,0xE5,0x6C,0x52,
    0x59,0xA6,0x74,0xD2,0xE6,0xF4,0xB4,0xC0,0xD1,0x66,0xAF,0xC2,0x39,0x4B,0x63,0xB6
};

static const uint8_t L_VEC[16] = {
    148, 32, 133, 16, 194, 192, 1, 251, 1, 192, 194, 16, 133, 32, 148, 1
};

static inline uint8_t gf_mul(uint8_t a, uint8_t b) {
    uint8_t res = 0;
    for (int i = 0; i < 8; i++) {
        if (b & 1u) {
            res ^= a;
        }
        uint8_t hi = a & 0x80u;
        a <<= 1;
        if (hi) {
            a ^= 0xC3u; // x^8 + x^7 + x^6 + x + 1
        }
        b >>= 1;
    }
    return res;
}

static void r_transform(uint8_t b[16]) {
    uint8_t acc = 0;
    for (int i = 0; i < 16; i++) {
        acc ^= gf_mul(b[i], L_VEC[i]);
    }
    for (int i = 15; i > 0; i--) {
        b[i] = b[i - 1];
    }
    b[0] = acc;
}

static void l_transform(uint8_t b[16]) {
    for (int i = 0; i < 16; i++) {
        r_transform(b);
    }
}

static void r_inv_transform(uint8_t b[16]) {
    uint8_t acc = b[0];
    for (int i = 0; i < 15; i++) {
        b[i] = b[i + 1];
        acc ^= gf_mul(b[i], L_VEC[i]);
    }
    b[15] = acc;
}

static void l_inv_transform(uint8_t b[16]) {
    for (int i = 0; i < 16; i++) {
        r_inv_transform(b);
    }
}

static inline void block_to_u64s(const uint8_t b[16], uint64_t *lo, uint64_t *hi) {
    memcpy(lo, b, 8);
    memcpy(hi, b + 8, 8);
}

void KuznyechikEngine::init_tables() {
    uint8_t pi_inv[256];
    for (int i = 0; i < 256; i++) {
        pi_inv[PI[i]] = static_cast<uint8_t>(i);
    }
    for (int i = 0; i < 256; i++) {
        kuz_mm_write_pi_inv(i, pi_inv[i]);
    }

    for (int i = 0; i < 16; i++) {
        for (int x = 0; x < 256; x++) {
            uint8_t fwd[16] = {};
            fwd[i] = PI[x];
            l_transform(fwd);
            uint64_t flo = 0, fhi = 0;
            block_to_u64s(fwd, &flo, &fhi);
            kuz_mm_write_ls_entry(i, x, flo, fhi);

            uint8_t inv[16] = {};
            inv[i] = pi_inv[x];
            l_inv_transform(inv);
            uint64_t ilo = 0, ihi = 0;
            block_to_u64s(inv, &ilo, &ihi);
            kuz_mm_write_inv_ls_entry(i, x, ilo, ihi);
        }
    }
    tables_built_ = true;
}

void KuznyechikEngine::set_key(const uint8_t key[32]) {
    if (!tables_built_) {
        init_tables();
    }

    memcpy(rkeys_[0].b, key, 16);
    memcpy(rkeys_[1].b, key + 16, 16);

    uint8_t k1[16], k2[16];
    memcpy(k1, rkeys_[0].b, 16);
    memcpy(k2, rkeys_[1].b, 16);

    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 8; j++) {
            uint8_t c[16] = {};
            c[15] = static_cast<uint8_t>(8 * i + j + 1);
            l_transform(c);

            uint8_t t[16];
            for (int m = 0; m < 16; m++) {
                t[m] = PI[static_cast<uint8_t>(k1[m] ^ c[m])];
            }
            l_transform(t);

            uint8_t next_k1[16];
            for (int m = 0; m < 16; m++) {
                next_k1[m] = static_cast<uint8_t>(t[m] ^ k2[m]);
            }
            memcpy(k2, k1, 16);
            memcpy(k1, next_k1, 16);
        }
        memcpy(rkeys_[2 * i + 2].b, k1, 16);
        memcpy(rkeys_[2 * i + 3].b, k2, 16);
    }

    for (int r = 0; r < 10; r++) {
        uint64_t lo = 0, hi = 0;
        block_to_u64s(rkeys_[r].b, &lo, &hi);
        kuz_mm_write_rkey(0, r, lo, hi);

        uint8_t inv_k[16];
        memcpy(inv_k, rkeys_[r].b, 16);
        if (r >= 1 && r <= 8) {
            l_inv_transform(inv_k);
        }
        block_to_u64s(inv_k, &lo, &hi);
        kuz_mm_write_rkey(1, r, lo, hi);
    }
    kuz_mm_set_ready(1);
}

bool KuznyechikEngine::encrypt_block(const uint8_t in[16], uint8_t out[16]) const {
    return kuz_mm_encrypt_block(in, out) == 0;
}

bool KuznyechikEngine::decrypt_block(const uint8_t in[16], uint8_t out[16]) const {
    uint8_t st[16];
    for (int i = 0; i < 16; i++) {
        st[i] = static_cast<uint8_t>(in[i] ^ rkeys_[9].b[i]);
    }
    l_inv_transform(st);
    return kuz_mm_decrypt_rounds(st, out) == 0;
}

bool KuznyechikEngine::ctr_crypt(const uint8_t iv[16], const uint8_t *in, uint8_t *out, int32_t num_blocks) const {
    return kuz_mm_ctr_crypt(iv, in, out, num_blocks) == 0;
}

void KuznyechikEngine::cbc_mac(const uint8_t *in, int32_t num_blocks, uint8_t tag[16]) const {
    kuz_mm_cbc_mac(in, num_blocks, tag);
}

} // namespace kuz
