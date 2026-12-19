#ifndef SIMD_STAGE1_HPP
#define SIMD_STAGE1_HPP

#include "json_types.hpp"
#include <stddef.h>
#include <stdint.h>

struct Stage1Index {
    uint32_t *indices;
    uint32_t count;
    uint32_t error_code;
};

ScanBlockResult scan_64_bytes_simd(const uint8_t *block, EscapeState *state);

Stage1Index simd_stage1_scan(
    const uint8_t *buf,
    size_t len,
    uint32_t *out_indices,
    uint32_t max_indices
);

#endif
