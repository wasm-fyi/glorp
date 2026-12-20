#pragma once

#include <stdint.h>
#include <stddef.h>
#include "xxhash.h"

namespace wtiny {

inline uint64_t hash_key64(uint64_t key, uint64_t seed = 0x9E3779B97F4A7C15ULL) {
    return XXH64(&key, sizeof(key), seed);
}

inline uint64_t mix_checksum(uint64_t acc, uint64_t val) {
    uint64_t buf[2] = { acc, val };
    return XXH64(buf, sizeof(buf), 0x517CC1B727220A95ULL);
}

} // namespace wtiny
