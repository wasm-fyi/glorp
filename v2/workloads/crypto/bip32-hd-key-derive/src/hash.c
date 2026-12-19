#include "hash.h"
#include "monocypher-ed25519.h"
#include <string.h>

static inline uint32_t rotr32(uint32_t x, int n) {
    return (x >> n) | (x << (32 - n));
}

static inline uint32_t rotl32(uint32_t x, int n) {
    return (x << n) | (x >> (32 - n));
}

static inline uint32_t load_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8)  | (uint32_t)p[3];
}

static inline void store_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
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

static const uint32_t K256[64] = {
    0x428a2f98u,0x71374491u,0xb5c0fbcfu,0xe9b5dba5u,0x3956c25bu,0x59f111f1u,0x923f82a4u,0xab1c5ed5u,
    0xd807aa98u,0x12835b01u,0x243185beu,0x550c7dc3u,0x72be5d74u,0x80deb1feu,0x9bdc06a7u,0xc19bf174u,
    0xe49b69c1u,0xefbe4786u,0x0fc19dc6u,0x240ca1ccu,0x2de92c6fu,0x4a7484aau,0x5cb0a9dcu,0x76f988dau,
    0x983e5152u,0xa831c66du,0xb00327c8u,0xbf597fc7u,0xc6e00bf3u,0xd5a79147u,0x06ca6351u,0x14292967u,
    0x27b70a85u,0x2e1b2138u,0x4d2c6dfcu,0x53380d13u,0x650a7354u,0x766a0abbu,0x81c2c92eu,0x92722c85u,
    0xa2bfe8a1u,0xa81a664bu,0xc24b8b70u,0xc76c51a3u,0xd192e819u,0xd6990624u,0xf40e3585u,0x106aa070u,
    0x19a4c116u,0x1e376c08u,0x2748774cu,0x34b0bcb5u,0x391c0cb3u,0x4ed8aa4au,0x5b9cca4fu,0x682e6ff3u,
    0x748f82eeu,0x78a5636fu,0x84c87814u,0x8cc70208u,0x90befffau,0xa4506cebu,0xbef9a3f7u,0xc67178f2u
};

static void sha256_compress(uint32_t state[8], const uint8_t block[64]) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++) w[i] = load_be32(block + i * 4);
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3);
        uint32_t s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
    uint32_t e = state[4], f = state[5], g = state[6], h = state[7];
    for (int i = 0; i < 64; i++) {
        uint32_t S1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t temp1 = h + S1 + ch + K256[i] + w[i];
        uint32_t S0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t temp2 = S0 + maj;
        h = g; g = f; f = e; e = d + temp1;
        d = c; c = b; b = a; a = temp1 + temp2;
    }
    state[0] += a; state[1] += b; state[2] += c; state[3] += d;
    state[4] += e; state[5] += f; state[6] += g; state[7] += h;
}

void sha256(const uint8_t *data, size_t len, uint8_t out[32]) {
    uint32_t state[8] = {
        0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
        0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
    };
    uint8_t block[64];
    size_t pos = 0;
    while (pos + 64 <= len) {
        sha256_compress(state, data + pos);
        pos += 64;
    }
    size_t rem = len - pos;
    memset(block, 0, 64);
    if (rem > 0) memcpy(block, data + pos, rem);
    block[rem] = 0x80;
    if (rem >= 56) {
        sha256_compress(state, block);
        memset(block, 0, 64);
    }
    uint64_t bitlen = (uint64_t)len * 8;
    for (int i = 0; i < 8; i++) {
        block[56 + i] = (uint8_t)(bitlen >> (56 - i * 8));
    }
    sha256_compress(state, block);
    for (int i = 0; i < 8; i++) store_be32(out + i * 4, state[i]);
}

static void ripemd160_compress(uint32_t state[5], const uint8_t block[64]) {
    static const uint8_t rl[80] = {
        0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,
        7,4,13,1,10,6,15,3,12,0,9,5,2,14,11,8,
        3,10,14,4,9,15,8,1,2,7,0,6,13,11,5,12,
        1,9,11,10,0,8,12,4,13,3,7,15,14,5,6,2,
        4,0,5,9,7,12,2,10,14,1,3,8,11,6,15,13
    };
    static const uint8_t rr[80] = {
        5,14,7,0,9,2,11,4,13,6,15,8,1,10,3,12,
        6,11,3,7,0,13,5,10,14,15,8,12,4,9,1,2,
        15,5,1,3,7,14,6,9,11,8,12,2,10,0,4,13,
        8,6,4,1,3,11,15,0,5,12,2,13,9,7,10,14,
        12,15,10,4,1,5,8,7,6,2,13,14,0,3,9,11
    };
    static const uint8_t sl[80] = {
        11,14,15,12,5,8,7,9,11,13,14,15,6,7,9,8,
        7,6,8,13,11,9,7,15,7,12,15,9,11,7,13,12,
        11,13,6,7,14,9,13,15,14,8,13,6,5,12,7,5,
        11,12,14,15,14,15,9,8,9,14,5,6,8,6,5,12,
        9,15,5,11,6,8,13,12,5,12,13,14,11,8,5,6
    };
    static const uint8_t sr[80] = {
        8,9,9,11,13,15,15,5,7,7,8,11,14,14,12,6,
        9,13,15,7,12,8,9,11,7,7,12,7,6,15,13,11,
        9,7,15,11,8,6,6,14,12,13,5,14,13,13,7,5,
        15,5,8,11,14,14,6,14,6,9,12,9,12,5,15,8,
        8,5,12,9,12,5,14,6,8,13,6,5,15,13,11,11
    };
    static const uint32_t kl[5] = { 0x00000000u, 0x5a827999u, 0x6ed9eba1u, 0x8f1bbcdcu, 0xa953fd4eu };
    static const uint32_t kr[5] = { 0x50a28be6u, 0x5c4dd124u, 0x6d703ef3u, 0x7a6d76e9u, 0x00000000u };

    uint32_t x[16];
    for (int i = 0; i < 16; i++) x[i] = load_le32(block + i * 4);

    uint32_t al = state[0], bl = state[1], cl = state[2], dl = state[3], el = state[4];
    uint32_t ar = state[0], br = state[1], cr = state[2], dr = state[3], er = state[4];

    for (int j = 0; j < 80; j++) {
        int r = j / 16;
        uint32_t fl, fr;
        if (r == 0)      { fl = bl ^ cl ^ dl;                 fr = br ^ (cr | ~dr); }
        else if (r == 1) { fl = (bl & cl) | (~bl & dl);       fr = (br & dr) | (cr & ~dr); }
        else if (r == 2) { fl = (bl | ~cl) ^ dl;              fr = (br | ~cr) ^ dr; }
        else if (r == 3) { fl = (bl & dl) | (cl & ~dl);       fr = (br & cr) | (~br & dr); }
        else             { fl = bl ^ (cl | ~dl);              fr = br ^ cr ^ dr; }

        uint32_t tl = rotl32(al + fl + x[rl[j]] + kl[r], sl[j]) + el;
        al = el; el = dl; dl = rotl32(cl, 10); cl = bl; bl = tl;

        uint32_t tr = rotl32(ar + fr + x[rr[j]] + kr[r], sr[j]) + er;
        ar = er; er = dr; dr = rotl32(cr, 10); cr = br; br = tr;
    }

    uint32_t t = state[1] + cl + dr;
    state[1] = state[2] + dl + er;
    state[2] = state[3] + el + ar;
    state[3] = state[4] + al + br;
    state[4] = state[0] + bl + cr;
    state[0] = t;
}

void ripemd160(const uint8_t *data, size_t len, uint8_t out[20]) {
    uint32_t state[5] = { 0x67452301u, 0xefcdab89u, 0x98badcfeu, 0x10325476u, 0xc3d2e1f0u };
    uint8_t block[64];
    size_t pos = 0;
    while (pos + 64 <= len) {
        ripemd160_compress(state, data + pos);
        pos += 64;
    }
    size_t rem = len - pos;
    memset(block, 0, 64);
    if (rem > 0) memcpy(block, data + pos, rem);
    block[rem] = 0x80;
    if (rem >= 56) {
        ripemd160_compress(state, block);
        memset(block, 0, 64);
    }
    uint64_t bitlen = (uint64_t)len * 8;
    for (int i = 0; i < 8; i++) block[56 + i] = (uint8_t)(bitlen >> (i * 8));
    ripemd160_compress(state, block);
    for (int i = 0; i < 5; i++) store_le32(out + i * 4, state[i]);
}

void hash160(const uint8_t *data, size_t len, uint8_t out[20]) {
    uint8_t tmp[32];
    sha256(data, len, tmp);
    ripemd160(tmp, 32, out);
}

void sha256d_4(const uint8_t *data, size_t len, uint8_t out[4]) {
    uint8_t h1[32], h2[32];
    sha256(data, len, h1);
    sha256(h1, 32, h2);
    memcpy(out, h2, 4);
}

void pbkdf2_hmac_sha512(
    const uint8_t *pass, size_t pass_len,
    const uint8_t *salt, size_t salt_len,
    uint32_t iterations,
    uint8_t *dk, size_t dk_len
) {
    uint8_t u[64], t[64], salt_blk[128];
    uint32_t block_idx = 1;
    size_t off = 0;
    while (off < dk_len) {
        size_t slen = salt_len > 120 ? 120 : salt_len;
        memcpy(salt_blk, salt, slen);
        store_be32(salt_blk + slen, block_idx);
        crypto_sha512_hmac(u, pass, pass_len, salt_blk, slen + 4);
        memcpy(t, u, 64);
        for (uint32_t it = 1; it < iterations; it++) {
            crypto_sha512_hmac(u, pass, pass_len, u, 64);
            for (int k = 0; k < 64; k++) t[k] ^= u[k];
        }
        size_t take = dk_len - off;
        if (take > 64) take = 64;
        memcpy(dk + off, t, take);
        off += take;
        block_idx++;
    }
}

static const char B58_ALPHABET[] = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";

size_t base58check_encode(const uint8_t *payload, size_t len, char *out, size_t out_cap) {
    uint8_t buf[128];
    if (len + 4 > sizeof(buf)) return 0;
    memcpy(buf, payload, len);
    sha256d_4(payload, len, buf + len);
    size_t total = len + 4;

    size_t zeros = 0;
    while (zeros < total && buf[zeros] == 0) zeros++;

    uint8_t digits[192];
    memset(digits, 0, sizeof(digits));
    size_t dlen = 0;

    for (size_t i = zeros; i < total; i++) {
        uint32_t carry = buf[i];
        size_t j = 0;
        for (size_t k = 0; k < dlen || carry != 0; k++, j++) {
            uint32_t val = (k < dlen ? (uint32_t)digits[k] * 256u : 0u) + carry;
            digits[k] = (uint8_t)(val % 58u);
            carry = val / 58u;
            if (k >= dlen) dlen = k + 1;
        }
    }

    size_t pos = 0;
    for (size_t i = 0; i < zeros && pos + 1 < out_cap; i++) out[pos++] = '1';
    for (size_t i = 0; i < dlen && pos + 1 < out_cap; i++) {
        out[pos++] = B58_ALPHABET[digits[dlen - 1 - i]];
    }
    out[pos] = '\0';
    return pos;
}

static int b58_val(char c) {
    for (int i = 0; i < 58; i++) {
        if (B58_ALPHABET[i] == c) return i;
    }
    return -1;
}

int base58check_decode(const char *str, size_t str_len, uint8_t *out, size_t *out_len) {
    size_t zeros = 0;
    while (zeros < str_len && str[zeros] == '1') zeros++;

    uint8_t bytes[128];
    memset(bytes, 0, sizeof(bytes));
    size_t blen = 0;

    for (size_t i = zeros; i < str_len; i++) {
        int v = b58_val(str[i]);
        if (v < 0) return 0;
        uint32_t carry = (uint32_t)v;
        for (size_t k = 0; k < blen || carry != 0; k++) {
            uint32_t val = (k < blen ? (uint32_t)bytes[k] * 58u : 0u) + carry;
            bytes[k] = (uint8_t)(val & 0xffu);
            carry = val >> 8;
            if (k >= blen) blen = k + 1;
        }
    }

    size_t total = zeros + blen;
    if (total < 4 || total > 128) return 0;

    uint8_t tmp[128];
    memset(tmp, 0, zeros);
    for (size_t i = 0; i < blen; i++) tmp[zeros + i] = bytes[blen - 1 - i];

    uint8_t chk[4];
    sha256d_4(tmp, total - 4, chk);
    if (memcmp(chk, tmp + total - 4, 4) != 0) return 0;

    *out_len = total - 4;
    memcpy(out, tmp, *out_len);
    return 1;
}
