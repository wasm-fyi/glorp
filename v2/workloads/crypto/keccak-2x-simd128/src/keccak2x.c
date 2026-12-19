#include "keccak2x.h"

static const uint64_t RC24[24] = {
    0x0000000000000001ULL, 0x0000000000008082ULL, 0x800000000000808aULL, 0x8000000080008000ULL,
    0x000000000000808bULL, 0x0000000080000001ULL, 0x8000000080008081ULL, 0x8000000000008009ULL,
    0x000000000000008aULL, 0x0000000000000088ULL, 0x0000000080008009ULL, 0x000000008000000aULL,
    0x000000008000808bULL, 0x800000000000008bULL, 0x8000000000008089ULL, 0x8000000000008003ULL,
    0x8000000000008002ULL, 0x8000000000000080ULL, 0x000000000000800aULL, 0x800000008000000aULL,
    0x8000000080008081ULL, 0x8000000000008080ULL, 0x0000000080000001ULL, 0x8000000080008008ULL,
};

static const int RHO_OFFSETS[24] = {
    1,  3,  6,  10, 15, 21, 28, 36,
    45, 55, 2,  14, 27, 41, 56, 8,
    25, 43, 62, 18, 39, 61, 20, 44,
};

static const int PI_LANES[24] = {
    10, 7,  11, 17, 18, 3,  5,  16,
    8,  21, 24, 4,  15, 23, 19, 13,
    12, 2,  20, 14, 22, 9,  6,  1,
};

static inline v128_t rol64_x2(v128_t v, int n) {
    return wasm_v128_or(wasm_i64x2_shl(v, n), wasm_u64x2_shr(v, 64 - n));
}

void keccak_f1600_2x(Keccak2xState* s) {
    v128_t* st = s->state;
    v128_t bc[5];

    for (int r = 0; r < 24; r++) {
        // Theta
        for (int x = 0; x < 5; x++) {
            bc[x] = wasm_v128_xor(
                wasm_v128_xor(st[x], st[x + 5]),
                wasm_v128_xor(st[x + 10], wasm_v128_xor(st[x + 15], st[x + 20]))
            );
        }
        for (int x = 0; x < 5; x++) {
            v128_t t = wasm_v128_xor(bc[(x + 4) % 5], rol64_x2(bc[(x + 1) % 5], 1));
            for (int y = 0; y < 25; y += 5) {
                st[y + x] = wasm_v128_xor(st[y + x], t);
            }
        }

        // Rho + Pi
        v128_t t = st[1];
        for (int i = 0; i < 24; i++) {
            int j = PI_LANES[i];
            bc[0] = st[j];
            st[j] = rol64_x2(t, RHO_OFFSETS[i]);
            t = bc[0];
        }

        // Chi using wasm_v128_andnot(b2, b1) = b2 & ~b1
        for (int y = 0; y < 25; y += 5) {
            for (int x = 0; x < 5; x++) {
                bc[x] = st[y + x];
            }
            for (int x = 0; x < 5; x++) {
                v128_t term = wasm_v128_andnot(bc[(x + 2) % 5], bc[(x + 1) % 5]);
                st[y + x] = wasm_v128_xor(bc[x], term);
            }
        }

        // Iota
        st[0] = wasm_v128_xor(st[0], wasm_i64x2_splat((int64_t)RC24[r]));
    }
}

static inline uint64_t load_le64(const uint8_t* p) {
    uint64_t v = 0;
    for (int i = 0; i < 8; i++) v |= ((uint64_t)p[i]) << (i * 8);
    return v;
}

static inline void store_le64(uint8_t* p, uint64_t v) {
    for (int i = 0; i < 8; i++) p[i] = (uint8_t)(v >> (i * 8));
}

static void keccak_2x_absorb_and_squeeze(
    const uint8_t* msg0, size_t len0, uint8_t* out0, size_t out_len0,
    const uint8_t* msg1, size_t len1, uint8_t* out1, size_t out_len1,
    uint8_t ds
) {
    const size_t rate = 136; // 17 * 8 bytes (Keccak-256 / SHA3-256 / SHAKE256)
    Keccak2xState ks;
    v128_t zero = wasm_i64x2_splat(0);
    for (int i = 0; i < 25; i++) ks.state[i] = zero;

    size_t off0 = 0, off1 = 0;
    bool done0 = false, done1 = false;
    uint8_t blk0[136], blk1[136];

    while (!done0 || !done1) {
        if (!done0) {
            size_t rem0 = len0 - off0;
            if (rem0 >= rate) {
                __builtin_memcpy(blk0, msg0 + off0, rate);
                off0 += rate;
            } else {
                __builtin_memset(blk0, 0, rate);
                if (rem0 > 0) __builtin_memcpy(blk0, msg0 + off0, rem0);
                blk0[rem0] = ds;
                blk0[rate - 1] |= 0x80;
                done0 = true;
            }
        } else {
            __builtin_memset(blk0, 0, rate);
        }

        if (!done1) {
            size_t rem1 = len1 - off1;
            if (rem1 >= rate) {
                __builtin_memcpy(blk1, msg1 + off1, rate);
                off1 += rate;
            } else {
                __builtin_memset(blk1, 0, rate);
                if (rem1 > 0) __builtin_memcpy(blk1, msg1 + off1, rem1);
                blk1[rem1] = ds;
                blk1[rate - 1] |= 0x80;
                done1 = true;
            }
        } else {
            __builtin_memset(blk1, 0, rate);
        }

        for (size_t i = 0; i < 17; i++) {
            uint64_t w0 = load_le64(blk0 + i * 8);
            uint64_t w1 = load_le64(blk1 + i * 8);
            ks.state[i] = wasm_v128_xor(ks.state[i], wasm_u64x2_make(w0, w1));
        }
        keccak_f1600_2x(&ks);
    }

    size_t squeezed0 = 0, squeezed1 = 0;
    while (squeezed0 < out_len0 || squeezed1 < out_len1) {
        for (size_t i = 0; i < 17 && (squeezed0 < out_len0 || squeezed1 < out_len1); i++) {
            uint64_t w0 = wasm_u64x2_extract_lane(ks.state[i], 0);
            uint64_t w1 = wasm_u64x2_extract_lane(ks.state[i], 1);
            if (squeezed0 < out_len0) {
                size_t take0 = out_len0 - squeezed0;
                if (take0 >= 8) {
                    store_le64(out0 + squeezed0, w0);
                    squeezed0 += 8;
                } else {
                    for (size_t b = 0; b < take0; b++) {
                        out0[squeezed0 + b] = (uint8_t)(w0 >> (b * 8));
                    }
                    squeezed0 += take0;
                }
            }
            if (squeezed1 < out_len1) {
                size_t take1 = out_len1 - squeezed1;
                if (take1 >= 8) {
                    store_le64(out1 + squeezed1, w1);
                    squeezed1 += 8;
                } else {
                    for (size_t b = 0; b < take1; b++) {
                        out1[squeezed1 + b] = (uint8_t)(w1 >> (b * 8));
                    }
                    squeezed1 += take1;
                }
            }
        }
        if (squeezed0 < out_len0 || squeezed1 < out_len1) {
            keccak_f1600_2x(&ks);
        }
    }
}

void sha3_256_2x(
    const uint8_t* msg0, size_t len0, uint8_t out0[32],
    const uint8_t* msg1, size_t len1, uint8_t out1[32]
) {
    keccak_2x_absorb_and_squeeze(msg0, len0, out0, 32, msg1, len1, out1, 32, 0x06);
}

void shake256_2x(
    const uint8_t* msg0, size_t len0, uint8_t* out0, size_t out_len0,
    const uint8_t* msg1, size_t len1, uint8_t* out1, size_t out_len1
) {
    keccak_2x_absorb_and_squeeze(msg0, len0, out0, out_len0, msg1, len1, out1, out_len1, 0x1f);
}
