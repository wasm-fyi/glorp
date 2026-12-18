#include "hllpp.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

/* HyperLogLog++ alpha_m for m = 16384: 0.7213 / (1 + 1.079 / m) */
static const double HLL_ALPHA_16384 = 0.7212524912;

/*
 * Empirical bias-correction LUT for p=14 (m=16384) across E in [11000, 81920].
 * Values represent (raw_estimate, bias = E_raw - n_true) sampled along the
 * Flajolet/Heule HyperLogLog++ p=14 bias curve.
 */
#define BIAS_LUT_LEN 20
static const double RAW_EST_LUT[BIAS_LUT_LEN] = {
    11000.0, 12500.0, 14000.0, 16000.0, 18000.0,
    20500.0, 23500.0, 27000.0, 31000.0, 35500.0,
    40500.0, 46000.0, 52000.0, 58000.0, 64000.0,
    69000.0, 73500.0, 77500.0, 80000.0, 82000.0
};

static const double BIAS_DATA_LUT[BIAS_LUT_LEN] = {
    957.0,  718.0,  515.0,  312.0,  168.0,
    58.0,   -18.0,  -62.0,  -78.0,  -76.0,
    -64.0,  -48.0,  -33.0,  -21.0,  -13.0,
    -8.0,   -5.0,   -3.0,   -1.5,   0.0
};

static inline uint32_t clz64(uint64_t x) {
    if (x == 0) return 64;
    return (uint32_t)__builtin_clzll(x);
}

uint8_t hll_get_reg6(const uint8_t *dense, uint32_t idx) {
    uint32_t bit_pos = idx * 6u;
    uint32_t byte_pos = bit_pos >> 3;
    uint32_t shift = bit_pos & 7u;
    uint32_t w = (uint32_t)dense[byte_pos];
    if (shift > 2u && (byte_pos + 1u) < HLL_DENSE_BYTES) {
        w |= ((uint32_t)dense[byte_pos + 1u]) << 8;
    }
    return (uint8_t)((w >> shift) & 0x3Fu);
}

void hll_set_reg6_max(uint8_t *dense, uint32_t idx, uint8_t rho) {
    uint8_t cur = hll_get_reg6(dense, idx);
    if (rho <= cur) return;

    uint32_t bit_pos = idx * 6u;
    uint32_t byte_pos = bit_pos >> 3;
    uint32_t shift = bit_pos & 7u;
    uint32_t mask = 0x3Fu << shift;

    uint32_t w = (uint32_t)dense[byte_pos];
    if (shift > 2u && (byte_pos + 1u) < HLL_DENSE_BYTES) {
        w |= ((uint32_t)dense[byte_pos + 1u]) << 8;
    }
    w = (w & ~mask) | (((uint32_t)rho & 0x3Fu) << shift);
    dense[byte_pos] = (uint8_t)(w & 0xFFu);
    if (shift > 2u && (byte_pos + 1u) < HLL_DENSE_BYTES) {
        dense[byte_pos + 1u] = (uint8_t)((w >> 8) & 0xFFu);
    }
}

static uint32_t encode_sparse(uint64_t hash) {
    /*
     * Top 25 bits = sparse index (idx_25).
     * Lower (64 - 14) = 50 bits determine rho_14 = clz(hash << 14) + 1 (1..51).
     * Pack (idx_25 << 6) | (rho_14 & 0x3F) into 31 bits of uint32_t.
     */
    uint32_t idx25 = (uint32_t)(hash >> (64 - HLL_SPARSE_P));
    uint64_t rem = hash << HLL_P;
    uint32_t rho = (rem == 0) ? (64u - HLL_P + 1u) : (clz64(rem) + 1u);
    if (rho > 63u) rho = 63u;
    return (idx25 << 6) | rho;
}

static void sort_u32(uint32_t *a, uint32_t n) {
    /* Shellsort / insertion sort: compact & fast under -Oz */
    for (uint32_t gap = n >> 1; gap > 0; gap >>= 1) {
        for (uint32_t i = gap; i < n; i++) {
            uint32_t tmp = a[i];
            uint32_t j = i;
            while (j >= gap && a[j - gap] > tmp) {
                a[j] = a[j - gap];
                j -= gap;
            }
            a[j] = tmp;
        }
    }
}

static uint32_t dedup_sorted_sparse(uint32_t *a, uint32_t n) {
    if (n == 0) return 0;
    uint32_t w = 0;
    uint32_t cur_idx = a[0] >> 6;
    uint32_t max_rho = a[0] & 0x3Fu;
    for (uint32_t i = 1; i < n; i++) {
        uint32_t idx = a[i] >> 6;
        uint32_t rho = a[i] & 0x3Fu;
        if (idx == cur_idx) {
            if (rho > max_rho) max_rho = rho;
        } else {
            a[w++] = (cur_idx << 6) | max_rho;
            cur_idx = idx;
            max_rho = rho;
        }
    }
    a[w++] = (cur_idx << 6) | max_rho;
    return w;
}

static void promote_to_dense(Hllpp *h) {
    if (h->is_dense) return;
    h->dense = (uint8_t *)glorp_calloc(HLL_DENSE_BYTES, 1);

    for (uint32_t i = 0; i < h->sparse_len; i++) {
        uint32_t e = h->sparse[i];
        uint32_t idx14 = e >> (6 + (HLL_SPARSE_P - HLL_P));
        uint8_t rho14 = (uint8_t)(e & 0x3Fu);
        hll_set_reg6_max(h->dense, idx14, rho14);
    }
    for (uint32_t i = 0; i < h->tmp_len; i++) {
        uint32_t e = h->tmp[i];
        uint32_t idx14 = e >> (6 + (HLL_SPARSE_P - HLL_P));
        uint8_t rho14 = (uint8_t)(e & 0x3Fu);
        hll_set_reg6_max(h->dense, idx14, rho14);
    }

    h->tmp_len = 0;
    h->sparse_len = 0;
    h->is_dense = true;
}

void hll_init(Hllpp *h) {
    h->is_dense = false;
    h->sparse_len = 0;
    h->sparse_cap = HLL_SPARSE_PROMOTE_CAP + HLL_TMP_CAP;
    h->sparse = (uint32_t *)glorp_malloc(h->sparse_cap * sizeof(uint32_t));
    h->tmp_len = 0;
    h->dense = NULL;
}

static void merge_sparse_arrays(
    const uint32_t *a, uint32_t na,
    const uint32_t *b, uint32_t nb,
    uint32_t *out, uint32_t *out_n
) {
    uint32_t i = 0, j = 0, k = 0;
    while (i < na && j < nb) {
        uint32_t ia = a[i] >> 6;
        uint32_t ib = b[j] >> 6;
        if (ia < ib) {
            out[k++] = a[i++];
        } else if (ib < ia) {
            out[k++] = b[j++];
        } else {
            uint32_t ra = a[i] & 0x3Fu;
            uint32_t rb = b[j] & 0x3Fu;
            out[k++] = (ia << 6) | (ra > rb ? ra : rb);
            i++;
            j++;
        }
    }
    while (i < na) out[k++] = a[i++];
    while (j < nb) out[k++] = b[j++];
    *out_n = k;
}

void hll_flush(Hllpp *h) {
    if (h->is_dense || h->tmp_len == 0) return;

    sort_u32(h->tmp, h->tmp_len);
    uint32_t tmp_n = dedup_sorted_sparse(h->tmp, h->tmp_len);

    if (h->sparse_len + tmp_n > HLL_SPARSE_PROMOTE_CAP) {
        h->tmp_len = tmp_n;
        promote_to_dense(h);
        return;
    }

    uint32_t *merged = (uint32_t *)glorp_malloc((h->sparse_len + tmp_n) * sizeof(uint32_t));
    uint32_t merged_n = 0;
    merge_sparse_arrays(h->sparse, h->sparse_len, h->tmp, tmp_n, merged, &merged_n);
    memcpy(h->sparse, merged, merged_n * sizeof(uint32_t));
    glorp_free(merged);

    h->sparse_len = merged_n;
    h->tmp_len = 0;

    if (h->sparse_len > HLL_SPARSE_PROMOTE_CAP) {
        promote_to_dense(h);
    }
}

void hll_add(Hllpp *h, const void *data, size_t len) {
    uint64_t hash = XXH64(data, len, 0x9E3779B97F4A7C15ULL);
    if (h->is_dense) {
        uint32_t idx = (uint32_t)(hash >> (64 - HLL_P));
        uint64_t rem = hash << HLL_P;
        uint8_t rho = (uint8_t)((rem == 0) ? (64u - HLL_P + 1u) : (clz64(rem) + 1u));
        if (rho > 63u) rho = 63u;
        hll_set_reg6_max(h->dense, idx, rho);
        return;
    }

    h->tmp[h->tmp_len++] = encode_sparse(hash);
    if (h->tmp_len >= HLL_TMP_CAP) {
        hll_flush(h);
    }
}

void hll_add_u64(Hllpp *h, uint64_t val) {
    hll_add(h, &val, sizeof(val));
}

void hll_merge(Hllpp *dst, Hllpp *src) {
    hll_flush(dst);
    hll_flush(src);

    if (src->is_dense) {
        if (!dst->is_dense) {
            promote_to_dense(dst);
        }
        for (uint32_t i = 0; i < HLL_M; i++) {
            uint8_t r = hll_get_reg6(src->dense, i);
            hll_set_reg6_max(dst->dense, i, r);
        }
        return;
    }

    if (dst->is_dense) {
        for (uint32_t i = 0; i < src->sparse_len; i++) {
            uint32_t e = src->sparse[i];
            uint32_t idx14 = e >> (6 + (HLL_SPARSE_P - HLL_P));
            uint8_t rho14 = (uint8_t)(e & 0x3Fu);
            hll_set_reg6_max(dst->dense, idx14, rho14);
        }
        return;
    }

    if (dst->sparse_len + src->sparse_len > HLL_SPARSE_PROMOTE_CAP) {
        promote_to_dense(dst);
        for (uint32_t i = 0; i < src->sparse_len; i++) {
            uint32_t e = src->sparse[i];
            uint32_t idx14 = e >> (6 + (HLL_SPARSE_P - HLL_P));
            uint8_t rho14 = (uint8_t)(e & 0x3Fu);
            hll_set_reg6_max(dst->dense, idx14, rho14);
        }
        return;
    }

    uint32_t *merged = (uint32_t *)glorp_malloc((dst->sparse_len + src->sparse_len) * sizeof(uint32_t));
    uint32_t merged_n = 0;
    merge_sparse_arrays(dst->sparse, dst->sparse_len, src->sparse, src->sparse_len, merged, &merged_n);
    memcpy(dst->sparse, merged, merged_n * sizeof(uint32_t));
    glorp_free(merged);
    dst->sparse_len = merged_n;
}

static double estimate_bias(double E) {
    if (E <= RAW_EST_LUT[0]) return BIAS_DATA_LUT[0];
    if (E >= RAW_EST_LUT[BIAS_LUT_LEN - 1]) return BIAS_DATA_LUT[BIAS_LUT_LEN - 1];

    for (int i = 1; i < BIAS_LUT_LEN; i++) {
        if (E <= RAW_EST_LUT[i]) {
            double x0 = RAW_EST_LUT[i - 1];
            double x1 = RAW_EST_LUT[i];
            double t = (E - x0) / (x1 - x0);
            return BIAS_DATA_LUT[i - 1] + t * (BIAS_DATA_LUT[i] - BIAS_DATA_LUT[i - 1]);
        }
    }
    return 0.0;
}

uint64_t hll_count(Hllpp *h) {
    hll_flush(h);

    if (!h->is_dense) {
        double m = (double)HLL_SPARSE_M;
        double v = m - (double)h->sparse_len;
        if (v <= 0.0) v = 1.0;
        double est = m * log(m / v);
        return (uint64_t)(est + 0.5);
    }

    double sum = 0.0;
    uint32_t zeros = 0;
    for (uint32_t i = 0; i < HLL_M; i++) {
        uint8_t r = hll_get_reg6(h->dense, i);
        if (r == 0) zeros++;
        sum += ldexp(1.0, -(int)r);
    }

    double m = (double)HLL_M;
    double raw_e = HLL_ALPHA_16384 * m * m / sum;
    double e_prime = (raw_e <= 5.0 * m) ? (raw_e - estimate_bias(raw_e)) : raw_e;

    double est = e_prime;
    if (zeros > 0) {
        double lin = m * log(m / (double)zeros);
        /* HLL++ threshold for p=14 is 11500 */
        if (lin <= 11500.0) {
            est = lin;
        }
    }
    if (est < 0.0) est = 0.0;
    return (uint64_t)(est + 0.5);
}
