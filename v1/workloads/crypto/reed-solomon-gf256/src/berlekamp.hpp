#ifndef GLORP_BERLEKAMP_HPP
#define GLORP_BERLEKAMP_HPP

#include <stddef.h>
#include <stdint.h>
#include "gf256.hpp"

namespace rs {

static constexpr size_t kCodewordBytes = 255;
static constexpr size_t kDataBytes = 223;
static constexpr size_t kParityBytes = 32;

struct DecodeResult {
    bool ok;
    uint8_t errors_corrected;
    uint8_t erasures_applied;
    uint8_t locator_degree;
};

void compute_syndromes(const GF256 &gf, const uint8_t codeword[kCodewordBytes],
                       uint8_t syndromes[kParityBytes], bool &all_zero);

DecodeResult decode_berlekamp_massey(const GF256 &gf,
                                     uint8_t codeword[kCodewordBytes],
                                     const uint8_t *erasure_positions,
                                     size_t num_erasures);

}  // namespace rs

#endif
