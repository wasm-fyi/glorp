#ifndef SIMD_PAGE_H
#define SIMD_PAGE_H

#include <stdint.h>

uint32_t bpt_lcp_simd(const uint8_t *a, const uint8_t *b, uint32_t max_len);
int32_t bpt_find_hint_simd(const uint32_t *hints, uint32_t count, uint32_t target_hint);
void bpt_memcpy(void *dst, const void *src, uint32_t n);
void bpt_memset(void *dst, uint8_t val, uint32_t n);

#endif
