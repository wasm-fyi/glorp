#include "fpc.h"
#include "glorp_shim.h"
#include <string.h>

/*
 * Bijective 3-bit code <-> non-zero residual byte count mapping.
 * Standard Burtscher FPC omits nz=4 (rounding 4 non-zero bytes up to 5) so that
 * 0..8 non-zero bytes fit into a 3-bit code (0..7).
 */
static const uint8_t k_code_to_nz[8] = { 0, 1, 2, 3, 5, 6, 7, 8 };
static const uint8_t k_zb_to_code[9] = { 7, 6, 5, 4, 4, 3, 2, 1, 0 };

static inline uint64_t double_to_bits(double d) {
    uint64_t u;
    memcpy(&u, &d, sizeof(u));
    return u;
}

static inline double bits_to_double(uint64_t u) {
    double d;
    memcpy(&d, &u, sizeof(d));
    return d;
}

static inline uint32_t count_leading_zero_bytes(uint64_t x) {
    if (x == 0) return 8u;
    return (uint32_t)(__builtin_clzll(x) >> 3);
}

static inline void write_u32_le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
    p[2] = (uint8_t)((v >> 16) & 0xffu);
    p[3] = (uint8_t)((v >> 24) & 0xffu);
}

static inline uint32_t read_u32_le(const uint8_t *p) {
    return (uint32_t)p[0] |
           ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

FpcState *fpc_create(void) {
    FpcState *st = (FpcState *)glorp_calloc(1, sizeof(FpcState));
    if (!st) return NULL;
    st->fcm = (uint64_t *)glorp_calloc(FPC_TABLE_SIZE, sizeof(uint64_t));
    st->dfcm = (uint64_t *)glorp_calloc(FPC_TABLE_SIZE, sizeof(uint64_t));
    if (!st->fcm || !st->dfcm) {
        fpc_destroy(st);
        return NULL;
    }
    return st;
}

void fpc_reset(FpcState *st) {
    if (!st) return;
    memset(st->fcm, 0, FPC_TABLE_SIZE * sizeof(uint64_t));
    memset(st->dfcm, 0, FPC_TABLE_SIZE * sizeof(uint64_t));
    st->hash1 = 0;
    st->hash2 = 0;
    st->last_val = 0;
}

void fpc_destroy(FpcState *st) {
    if (!st) return;
    if (st->fcm) glorp_free(st->fcm);
    if (st->dfcm) glorp_free(st->dfcm);
    glorp_free(st);
}

static inline uint8_t encode_one(
    FpcState *st,
    uint64_t val,
    uint64_t *xor_out,
    FpcStats *stats
) {
    uint64_t pred1 = st->fcm[st->hash1];
    uint64_t pred2 = st->last_val + st->dfcm[st->hash2];

    /* Update predictor tables and rolling hashes */
    st->fcm[st->hash1] = val;
    st->hash1 = (uint32_t)(((st->hash1 << 6) ^ (uint32_t)(val >> 48)) & FPC_TABLE_MASK);

    st->dfcm[st->hash2] = val - st->last_val;
    st->hash2 = (uint32_t)(((st->hash2 << 2) ^ (uint32_t)((val - st->last_val) >> 40)) & FPC_TABLE_MASK);
    st->last_val = val;

    uint64_t xor1 = val ^ pred1;
    uint64_t xor2 = val ^ pred2;

    uint32_t zb1 = count_leading_zero_bytes(xor1);
    uint32_t zb2 = count_leading_zero_bytes(xor2);

    uint8_t pred_bit;
    uint64_t best_xor;
    uint32_t best_zb;

    if (zb1 >= zb2) {
        pred_bit = 0;
        best_xor = xor1;
        best_zb = zb1;
        if (stats) stats->fcm_selected++;
    } else {
        pred_bit = 1;
        best_xor = xor2;
        best_zb = zb2;
        if (stats) stats->dfcm_selected++;
    }

    if (stats) {
        stats->zero_byte_hist[best_zb]++;
        if (best_zb == 8u) stats->exact_matches++;
    }

    *xor_out = best_xor;
    uint8_t code = k_zb_to_code[best_zb];
    return (uint8_t)((pred_bit << 3) | (code & 0x07u));
}

size_t fpc_compress(
    FpcState *st,
    const double *input,
    size_t count,
    uint8_t *out_buf,
    size_t out_cap,
    FpcStats *stats_out
) {
    if (!st || !input || !out_buf || count == 0 || out_cap < 4) return 0;

    FpcStats local_stats;
    memset(&local_stats, 0, sizeof(local_stats));
    local_stats.total_doubles = count;

    write_u32_le(out_buf, (uint32_t)count);
    size_t pos = 4;

    for (size_t i = 0; i < count; i += 2) {
        uint64_t xor0 = 0;
        uint8_t hdr0 = encode_one(st, double_to_bits(input[i]), &xor0, &local_stats);
        uint8_t nz0 = k_code_to_nz[hdr0 & 0x07u];

        uint64_t xor1 = 0;
        uint8_t hdr1 = 0;
        uint8_t nz1 = 0;
        bool has_second = (i + 1 < count);
        if (has_second) {
            hdr1 = encode_one(st, double_to_bits(input[i + 1]), &xor1, &local_stats);
            nz1 = k_code_to_nz[hdr1 & 0x07u];
        }

        if (pos + 1u + nz0 + nz1 > out_cap) return 0;

        out_buf[pos++] = (uint8_t)((hdr0 << 4) | (hdr1 & 0x0fu));

        for (uint8_t b = 0; b < nz0; b++) {
            out_buf[pos++] = (uint8_t)((xor0 >> (b * 8u)) & 0xffu);
        }
        if (has_second) {
            for (uint8_t b = 0; b < nz1; b++) {
                out_buf[pos++] = (uint8_t)((xor1 >> (b * 8u)) & 0xffu);
            }
        }
    }

    local_stats.compressed_bytes = pos;
    if (stats_out) *stats_out = local_stats;
    return pos;
}

__attribute__((noinline))
static uint64_t decode_one(
    FpcState *st,
    uint32_t hdr,
    const uint8_t *in_buf,
    size_t *pos,
    size_t in_len,
    bool *ok
) {
    uint32_t pred_bit = hdr & 8u;
    uint32_t nz = k_code_to_nz[hdr & 7u];
    if (*pos + nz > in_len) {
        *ok = false;
        return 0;
    }

    uint64_t xval = 0;
    for (uint32_t b = 0; b < nz; b++) {
        xval |= ((uint64_t)in_buf[(*pos)++]) << (b * 8u);
    }

    uint64_t pred = (pred_bit == 0u)
        ? st->fcm[st->hash1]
        : (st->last_val + st->dfcm[st->hash2]);
    uint64_t val = pred ^ xval;

    st->fcm[st->hash1] = val;
    st->hash1 = (uint32_t)(((st->hash1 << 6) ^ (uint32_t)(val >> 48)) & FPC_TABLE_MASK);

    st->dfcm[st->hash2] = val - st->last_val;
    st->hash2 = (uint32_t)(((st->hash2 << 2) ^ (uint32_t)((val - st->last_val) >> 40)) & FPC_TABLE_MASK);
    st->last_val = val;

    *ok = true;
    return val;
}

size_t fpc_decompress(
    FpcState *st,
    const uint8_t *in_buf,
    size_t in_len,
    double *output,
    size_t out_cap
) {
    if (!st || !in_buf || !output || in_len < 4) return 0;
    uint32_t count = read_u32_le(in_buf);
    if (count == 0 || (size_t)count > out_cap) return 0;

    size_t pos = 4;
    for (size_t i = 0; i < count; i += 2) {
        if (pos >= in_len) return 0;
        uint32_t packed_hdr = (uint32_t)in_buf[pos++];
        uint32_t hdr0 = (packed_hdr >> 4) & 0x0fu;
        uint32_t hdr1 = packed_hdr & 0x0fu;

        bool ok = false;
        uint64_t v0 = decode_one(st, hdr0, in_buf, &pos, in_len, &ok);
        if (!ok) return 0;
        output[i] = bits_to_double(v0);

        if (i + 1 < count) {
            uint64_t v1 = decode_one(st, hdr1, in_buf, &pos, in_len, &ok);
            if (!ok) return 0;
            output[i + 1] = bits_to_double(v1);
        }
    }

    if (pos != in_len) return 0;
    return (size_t)count;
}
