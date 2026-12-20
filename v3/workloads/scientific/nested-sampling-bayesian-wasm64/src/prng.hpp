#ifndef NESTED_SAMPLING_PRNG_HPP
#define NESTED_SAMPLING_PRNG_HPP

#include <math.h>
#include <stdint.h>

namespace ns {

struct Rng {
    uint64_t s[4];
    bool has_spare;
    double spare;

    static inline uint64_t splitmix64(uint64_t& x) {
        uint64_t z = (x += 0x9e3779b97f4a7c15ULL);
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
        return z ^ (z >> 31);
    }

    static inline uint64_t rotl(uint64_t x, int k) {
        return (x << k) | (x >> (64 - k));
    }

    void seed(uint64_t seed_val) {
        uint64_t x = seed_val;
        s[0] = splitmix64(x);
        s[1] = splitmix64(x);
        s[2] = splitmix64(x);
        s[3] = splitmix64(x);
        has_spare = false;
        spare = 0.0;
    }

    uint64_t next_u64() {
        uint64_t result = rotl(s[1] * 5ULL, 7) * 9ULL;
        uint64_t t = s[1] << 17;
        s[2] ^= s[0];
        s[3] ^= s[1];
        s[1] ^= s[2];
        s[0] ^= s[3];
        s[2] ^= t;
        s[3] = rotl(s[3], 45);
        return result;
    }

    // Uniform in (0, 1)
    double uniform01() {
        uint64_t u = next_u64() >> 11;
        return (static_cast<double>(u) + 0.5) * (1.0 / 9007199254740992.0);
    }

    int uniform_int(int bound) {
        if (bound <= 1) return 0;
        return static_cast<int>(next_u64() % static_cast<uint64_t>(bound));
    }

    double normal01() {
        if (has_spare) {
            has_spare = false;
            return spare;
        }
        double u1 = uniform01();
        double u2 = uniform01();
        if (u1 < 1e-15) u1 = 1e-15;
        double r = sqrt(-2.0 * log(u1));
        double theta = 2.0 * M_PI * u2;
        spare = r * sin(theta);
        has_spare = true;
        return r * cos(theta);
    }

    // Uniformly sample a point inside the d-dimensional unit ball.
    void uniform_unit_ball(int d, double* out) {
        double norm2 = 0.0;
        for (int i = 0; i < d; i++) {
            double g = normal01();
            out[i] = g;
            norm2 += g * g;
        }
        double inv_norm = (norm2 > 1e-30) ? (1.0 / sqrt(norm2)) : 1.0;
        double u = uniform01();
        double radius = pow(u, 1.0 / static_cast<double>(d));
        double scale = radius * inv_norm;
        for (int i = 0; i < d; i++) {
            out[i] *= scale;
        }
    }
};

} // namespace ns

#endif
