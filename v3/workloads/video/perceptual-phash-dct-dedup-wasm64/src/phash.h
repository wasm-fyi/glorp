#ifndef GLORP_PHASH_H
#define GLORP_PHASH_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    double cos_tbl[9][32]; /* k = 0..8, n = 0..31 */
} PhashCtx;

void phash_init(PhashCtx* ctx);
uint64_t phash_compute_luma(const PhashCtx* ctx, const uint8_t* luma, uint16_t width, uint16_t height, uint16_t stride);
uint32_t phash_hamming(uint64_t a, uint64_t b);

#endif
