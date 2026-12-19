#pragma once
#include <stdint.h>
#include <math.h>
#include "glorp_shim.h"

struct DetRng {
    uint64_t state;

    explicit DetRng(uint64_t seed) : state(seed) {}

    uint64_t nextU64() {
        return glorp_splitmix64(&state);
    }

    // Strict open interval (0, 1) to avoid log(0) or tan(+-pi/2)
    double nextOpen01() {
        uint64_t r = nextU64() >> 11; // 53 bits
        return ((double)r + 0.5) * (1.0 / 9007199254740992.0);
    }

    double nextUniform01() {
        uint64_t r = nextU64() >> 11;
        return (double)r * (1.0 / 9007199254740992.0);
    }

    uint32_t nextBound(uint32_t n) {
        return (uint32_t)(nextU64() % (uint64_t)n);
    }

    double nextNormal(double mean, double stdDev) {
        double u1 = nextOpen01();
        double u2 = nextUniform01();
        double z = sqrt(-2.0 * log(u1)) * cos(2.0 * M_PI * u2);
        return mean + stdDev * z;
    }

    double nextCauchy(double loc, double scale) {
        double u = nextOpen01();
        // Clamp away from exact 0 / 1
        if (u < 1e-6) u = 1e-6;
        if (u > 1.0 - 1e-6) u = 1.0 - 1e-6;
        return loc + scale * tan(M_PI * (u - 0.5));
    }
};
