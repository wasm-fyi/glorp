#pragma once

#include <stddef.h>
#include <stdint.h>

extern "C" {
#include "glorp_shim.h"
}

template <typename T>
inline T* arena_alloc(size_t count) {
    if (count == 0) return nullptr;
    return static_cast<T*>(glorp_malloc(count * sizeof(T)));
}

template <typename T>
inline T* arena_calloc(size_t count) {
    if (count == 0) return nullptr;
    return static_cast<T*>(glorp_calloc(count, sizeof(T)));
}

struct SplitMix64 {
    uint64_t state;

    explicit constexpr SplitMix64(uint64_t seed) : state(seed) {}

    inline uint64_t next_u64() {
        uint64_t z = (state += 0x9e3779b97f4a7c15ULL);
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
        return z ^ (z >> 31);
    }

    inline uint32_t next_u32(uint32_t bound) {
        return static_cast<uint32_t>(next_u64() % bound);
    }
};
