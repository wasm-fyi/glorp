#ifndef HLLPP_H
#define HLLPP_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define HLL_P 14
#define HLL_M (1u << HLL_P)           /* 16384 registers */
#define HLL_REG_BITS 6
#define HLL_DENSE_BYTES ((HLL_M * HLL_REG_BITS) / 8) /* 12288 bytes */
#define HLL_SPARSE_P 25
#define HLL_SPARSE_M (1u << HLL_SPARSE_P)
#define HLL_SPARSE_PROMOTE_CAP 2048
#define HLL_TMP_CAP 256

typedef struct {
    bool is_dense;
    uint32_t sparse_len;
    uint32_t sparse_cap;
    uint32_t *sparse;
    uint32_t tmp_len;
    uint32_t tmp[HLL_TMP_CAP];
    uint8_t *dense; /* 16384 x 6-bit packed registers (12288 bytes) */
} Hllpp;

void hll_init(Hllpp *h);
void hll_add(Hllpp *h, const void *data, size_t len);
void hll_add_u64(Hllpp *h, uint64_t val);
void hll_flush(Hllpp *h);
void hll_merge(Hllpp *dst, Hllpp *src);
uint64_t hll_count(Hllpp *h);
uint8_t hll_get_reg6(const uint8_t *dense, uint32_t idx);
void hll_set_reg6_max(uint8_t *dense, uint32_t idx, uint8_t rho);

#endif
