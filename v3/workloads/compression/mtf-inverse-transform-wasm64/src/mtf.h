#ifndef MTF_H
#define MTF_H

#include <stdint.h>

typedef struct {
    uint32_t zero_count;
    uint32_t small_count; /* indices <= 3 */
} mtf_stats_t;

void mtf_encode(const uint8_t *in, uint8_t *out, uint32_t len, mtf_stats_t *stats);
void mtf_decode(const uint8_t *in, uint8_t *out, uint32_t len);

#endif
