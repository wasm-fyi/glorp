#ifndef GLORP_DITHER_HPP
#define GLORP_DITHER_HPP

#include <stdint.h>

enum class DitherMode : uint8_t {
    None = 0,
    Rpdf = 1,
    Tpdf = 2,
    HighPassTpdf = 3,
};

struct XorshiftDither {
    uint64_t state;
    float prev_u;

    void reset(uint64_t seed) {
        state = seed ? seed : 0x9E3779B97F4A7C15ULL;
        prev_u = 0.5f;
    }

    uint32_t next_u32() {
        uint64_t x = state;
        x ^= x >> 12;
        x ^= x << 25;
        x ^= x >> 27;
        state = x;
        return static_cast<uint32_t>((x * 0x2545F4914F6CDD1DULL) >> 32);
    }

    // Uniform in [0.0, 1.0) using top 24 bits for exact IEEE-754 float spacing
    float next_uniform01() {
        return static_cast<float>(next_u32() >> 8) * (1.0f / 16777216.0f);
    }

    float sample(DitherMode mode) {
        switch (mode) {
            case DitherMode::None:
                return 0.0f;
            case DitherMode::Rpdf:
                return next_uniform01() - 0.5f;
            case DitherMode::Tpdf: {
                float u1 = next_uniform01();
                float u2 = next_uniform01();
                return u1 - u2; // range (-1, 1), variance = 1/6
            }
            case DitherMode::HighPassTpdf: {
                float u = next_uniform01();
                float d = u - prev_u; // first-order high-pass shaped TPDF in (-1, 1)
                prev_u = u;
                return d;
            }
        }
        return 0.0f;
    }
};

#endif
