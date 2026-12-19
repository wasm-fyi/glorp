#pragma once

#include <stdint.h>
#include <stddef.h>

namespace bc7 {

struct ModeDesc {
    uint8_t mode;
    uint8_t subsets;
    uint8_t partition_bits;
    uint8_t rotation_bits;
    uint8_t index_sel_bits;
    uint8_t color_bits;
    uint8_t alpha_bits;
    uint8_t endpoint_pbits;
    uint8_t shared_pbits;
    uint8_t index_bits;
    uint8_t index2_bits;
};

extern const ModeDesc kModes[8];
extern const uint8_t kPartition2[64][16];
extern const uint8_t kPartition3[64][16];
extern const uint8_t kAnchor2[64];
extern const uint8_t kAnchor3_1[64];
extern const uint8_t kAnchor3_2[64];
extern const uint8_t kWeights2[4];
extern const uint8_t kWeights3[8];
extern const uint8_t kWeights4[16];

// Global offset pointers to exercise extended-const initialization
extern const uintptr_t kPart2TableEndAddr;
extern const uintptr_t kPart3TableEndAddr;

inline uint8_t unquantize(uint8_t val, uint8_t bits) {
    if (bits >= 8) return val;
    uint8_t shifted = static_cast<uint8_t>(val << (8 - bits));
    return static_cast<uint8_t>(shifted | (shifted >> bits));
}

inline uint8_t interpolate_chan(uint8_t e0, uint8_t e1, uint8_t w) {
    return static_cast<uint8_t>((((64u - w) * e0 + w * e1 + 32u) >> 6));
}

} // namespace bc7
