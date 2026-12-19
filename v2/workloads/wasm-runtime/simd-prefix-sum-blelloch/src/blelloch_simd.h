#ifndef BLELLOCH_SIMD_H
#define BLELLOCH_SIMD_H

#include <stdint.h>

void simd_inclusive_scan_i32(const int32_t *src, int32_t *dst, int32_t *scratch_blocks, int32_t n);
void simd_exclusive_scan_i32(const int32_t *src, int32_t *dst, int32_t *scratch_blocks, int32_t n);
int32_t simd_stream_compact_gt_i32(const int32_t *src, int32_t *dst, int32_t *flags, int32_t *offsets, int32_t *scratch_blocks, int32_t n, int32_t threshold);
void simd_bulk_copy_i32(int32_t *dst, const int32_t *src, int32_t n);

#endif
