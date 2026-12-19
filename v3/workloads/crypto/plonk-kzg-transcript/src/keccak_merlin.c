#include "keccak_merlin.h"
#include <string.h>

static const uint64_t KECCAK_RC[24] = {
    0x0000000000000001ULL, 0x0000000000008082ULL, 0x800000000000808aULL, 0x8000000080008000ULL,
    0x000000000000808bULL, 0x0000000080000001ULL, 0x8000000080008081ULL, 0x8000000000008009ULL,
    0x000000000000008aULL, 0x0000000000000088ULL, 0x0000000080008009ULL, 0x000000008000000aULL,
    0x000000008000808bULL, 0x800000000000008bULL, 0x8000000000008089ULL, 0x8000000000008003ULL,
    0x8000000000008002ULL, 0x8000000000000080ULL, 0x000000000000800aULL, 0x800000008000000aULL,
    0x8000000080008081ULL, 0x8000000000008080ULL, 0x0000000080000001ULL, 0x8000000080008008ULL
};

static const int KECCAK_ROTC[24] = {
    1,  3,  6,  10, 15, 21, 28, 36, 45, 55, 2,  14,
    27, 41, 56, 8,  25, 43, 62, 18, 39, 61, 20, 44
};

static const int KECCAK_PILN[24] = {
    10, 7,  11, 17, 18, 3, 5,  16, 8,  21, 24, 4,
    15, 23, 19, 13, 12, 2, 20, 14, 22, 9,  6,  1
};

static inline uint64_t rotl64(uint64_t x, int n) {
    return (n == 0) ? x : ((x << n) | (x >> (64 - n)));
}

static void keccak_f1600(uint64_t st[25]) {
    uint64_t bc[5];
    for (int r = 0; r < 24; r++) {
        for (int i = 0; i < 5; i++) {
            bc[i] = st[i] ^ st[i + 5] ^ st[i + 10] ^ st[i + 15] ^ st[i + 20];
        }
        for (int i = 0; i < 5; i++) {
            uint64_t t = bc[(i + 4) % 5] ^ rotl64(bc[(i + 1) % 5], 1);
            for (int j = 0; j < 25; j += 5) st[j + i] ^= t;
        }
        uint64_t t = st[1];
        for (int i = 0; i < 24; i++) {
            int j = KECCAK_PILN[i];
            bc[0] = st[j];
            st[j] = rotl64(t, KECCAK_ROTC[i]);
            t = bc[0];
        }
        for (int j = 0; j < 25; j += 5) {
            for (int i = 0; i < 5; i++) bc[i] = st[j + i];
            for (int i = 0; i < 5; i++) {
                st[j + i] ^= (~bc[(i + 1) % 5]) & bc[(i + 2) % 5];
            }
        }
        st[0] ^= KECCAK_RC[r];
    }
}

void keccak256(uint8_t out[32], const uint8_t *in, size_t len) {
    uint64_t st[25];
    memset(st, 0, sizeof(st));
    uint8_t blk[136];
    size_t off = 0;
    while (len - off >= 136) {
        for (int i = 0; i < 17; i++) {
            uint64_t w = 0;
            memcpy(&w, in + off + i * 8, 8);
            st[i] ^= w;
        }
        keccak_f1600(st);
        off += 136;
    }
    memset(blk, 0, sizeof(blk));
    size_t rem = len - off;
    if (rem > 0) memcpy(blk, in + off, rem);
    blk[rem] = 0x01;
    blk[135] |= 0x80;
    for (int i = 0; i < 17; i++) {
        uint64_t w = 0;
        memcpy(&w, blk + i * 8, 8);
        st[i] ^= w;
    }
    keccak_f1600(st);
    memcpy(out, st, 32);
}

static void merlin_absorb(merlin_transcript_t *tr, uint8_t tag, const uint8_t *data, size_t len) {
    uint8_t buf[136];
    size_t pos = 0;
    buf[pos++] = tag;
    buf[pos++] = (uint8_t)(len & 0xffu);
    buf[pos++] = (uint8_t)((len >> 8) & 0xffu);
    buf[pos++] = (uint8_t)((len >> 16) & 0xffu);
    buf[pos++] = (uint8_t)((len >> 24) & 0xffu);

    size_t off = 0;
    while (off < len) {
        size_t space = 136 - pos;
        size_t take = (len - off < space) ? (len - off) : space;
        memcpy(buf + pos, data + off, take);
        pos += take;
        off += take;
        if (pos == 136) {
            for (int i = 0; i < 17; i++) {
                uint64_t w = 0;
                memcpy(&w, buf + i * 8, 8);
                tr->st[i] ^= w;
            }
            keccak_f1600(tr->st);
            pos = 0;
        }
    }
    if (pos > 0) {
        memset(buf + pos, 0, 136 - pos);
        buf[pos] = 0x04;
        buf[135] |= 0x80;
        for (int i = 0; i < 17; i++) {
            uint64_t w = 0;
            memcpy(&w, buf + i * 8, 8);
            tr->st[i] ^= w;
        }
        keccak_f1600(tr->st);
    }
}

void merlin_init(merlin_transcript_t *tr, const char *domain) {
    memset(tr, 0, sizeof(*tr));
    merlin_absorb(tr, 0x01, (const uint8_t *)"Merlin-Keccak-v1.0", 18);
    merlin_absorb(tr, 0x02, (const uint8_t *)domain, strlen(domain));
}

void merlin_append_bytes(merlin_transcript_t *tr, const char *label, const uint8_t *data, size_t len) {
    merlin_absorb(tr, 0x10, (const uint8_t *)label, strlen(label));
    merlin_absorb(tr, 0x11, data, len);
}

void merlin_append_fr(merlin_transcript_t *tr, const char *label, const u256_t *fr_mont) {
    u256_t plain;
    fr_from_mont(&plain, fr_mont);
    uint8_t be[32];
    u256_to_be(be, &plain);
    merlin_append_bytes(tr, label, be, 32);
}

void merlin_append_g1(merlin_transcript_t *tr, const char *label, const g1_aff_t *pt) {
    uint8_t buf[65];
    if (pt->inf) {
        memset(buf, 0, sizeof(buf));
        buf[0] = 0x00;
    } else {
        u256_t xp, yp;
        fp_from_mont(&xp, &pt->x);
        fp_from_mont(&yp, &pt->y);
        buf[0] = 0x04;
        u256_to_be(buf + 1, &xp);
        u256_to_be(buf + 33, &yp);
    }
    merlin_append_bytes(tr, label, buf, 65);
}

void merlin_challenge_fr(merlin_transcript_t *tr, const char *label, u256_t *fr_mont_out) {
    merlin_absorb(tr, 0x20, (const uint8_t *)label, strlen(label));
    uint8_t ctr_bytes[4];
    ctr_bytes[0] = (uint8_t)(tr->counter & 0xffu);
    ctr_bytes[1] = (uint8_t)((tr->counter >> 8) & 0xffu);
    ctr_bytes[2] = (uint8_t)((tr->counter >> 16) & 0xffu);
    ctr_bytes[3] = (uint8_t)((tr->counter >> 24) & 0xffu);
    tr->counter++;
    merlin_absorb(tr, 0x21, ctr_bytes, 4);

    uint8_t out[32];
    memcpy(out, tr->st, 32);
    keccak_f1600(tr->st);
    fr_from_be_reduce(fr_mont_out, out);
    if (u256_is_zero(fr_mont_out)) {
        fr_one(fr_mont_out);
    }
}
