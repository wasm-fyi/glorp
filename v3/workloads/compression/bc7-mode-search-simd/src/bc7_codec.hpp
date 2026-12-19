#pragma once

#include <stdint.h>

namespace bc7 {

struct EncodeStats {
    uint32_t mode_counts[8];
    uint64_t total_ssd;
};

struct BlockResult {
    uint8_t mode;
    uint32_t ssd;
};

void decode_block(const uint8_t block16[16], uint8_t out_rgba64[64]);
BlockResult encode_block_all_modes(const uint8_t orig64[64], uint8_t out_block16[16]);

} // namespace bc7
