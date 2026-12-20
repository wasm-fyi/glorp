#include "bridson.h"
#include "glorp_shim.h"
#include <math.h>
#include <stdint.h>
#include <string.h>

static inline uint32_t f32_bits(float v) {
    uint32_t b = 0;
    memcpy(&b, &v, sizeof(b));
    return b;
}

static inline uint64_t fnv1a64_u32(uint64_t h, uint32_t v) {
    for (int s = 0; s < 32; s += 8) {
        h ^= (uint64_t)((v >> s) & 0xffu);
        h *= 1099511628211ULL;
    }
    return h;
}

static inline uint64_t fnv1a64_u64(uint64_t h, uint64_t v) {
    for (int s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xffULL;
        h *= 1099511628211ULL;
    }
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t checksum = 14695981039346656037ULL;

    // 1. Dense 2D uniform blue-noise sampling (100x100 domain, r = 2.8)
    Poisson2DResult r2a = {0};
    if (!bridson_sample_2d(100.0f, 100.0f, 2.8f, 30, NULL, 0, 0x42726964736f6e31ULL, &r2a)) {
        return 0xDEAD0001ULL;
    }
    PoissonQuality q2a = bridson_verify_2d(&r2a, 100.0f, 100.0f);
    if (!q2a.valid || r2a.count < 500) {
        return 0xDEAD0002ULL;
    }
    checksum = fnv1a64_u64(checksum, (uint64_t)r2a.count);
    checksum = fnv1a64_u32(checksum, f32_bits(q2a.min_pair_dist));
    checksum = fnv1a64_u32(checksum, f32_bits(q2a.mean_nn_dist));
    for (size_t i = 0; i < r2a.count; i += 5) {
        checksum = fnv1a64_u32(checksum, f32_bits(r2a.samples[i].x));
        checksum = fnv1a64_u32(checksum, f32_bits(r2a.samples[i].y));
    }
    glorp_free(r2a.samples);

    // 2. 2D Bridson sampling with circular boundary obstacles
    const CircleObstacle obs[3] = {
        { 30.0f, 35.0f, 14.0f },
        { 72.0f, 68.0f, 16.0f },
        { 68.0f, 25.0f, 10.0f }
    };
    Poisson2DResult r2b = {0};
    if (!bridson_sample_2d(100.0f, 100.0f, 2.4f, 32, obs, 3, 0x42726964736f6e32ULL, &r2b)) {
        return 0xDEAD0003ULL;
    }
    PoissonQuality q2b = bridson_verify_2d(&r2b, 100.0f, 100.0f);
    if (!q2b.valid || r2b.count < 500) {
        return 0xDEAD0004ULL;
    }
    for (size_t i = 0; i < r2b.count; ++i) {
        for (size_t o = 0; o < 3; ++o) {
            float dx = r2b.samples[i].x - obs[o].cx;
            float dy = r2b.samples[i].y - obs[o].cy;
            if (dx * dx + dy * dy <= obs[o].radius * obs[o].radius) {
                return 0xDEAD0005ULL;
            }
        }
    }
    checksum = fnv1a64_u64(checksum, (uint64_t)r2b.count);
    checksum = fnv1a64_u32(checksum, f32_bits(q2b.packing_density));
    glorp_free(r2b.samples);

    // 3. 3D Bridson blue-noise volumetric sampling (40x40x40 cube, r = 4.2)
    Poisson3DResult r3 = {0};
    if (!bridson_sample_3d(40.0f, 40.0f, 40.0f, 4.2f, 28, 0x42726964736f6e33ULL, &r3)) {
        return 0xDEAD0006ULL;
    }
    PoissonQuality q3 = bridson_verify_3d(&r3, 40.0f, 40.0f, 40.0f);
    if (!q3.valid || r3.count < 200) {
        return 0xDEAD0007ULL;
    }
    checksum = fnv1a64_u64(checksum, (uint64_t)r3.count);
    checksum = fnv1a64_u32(checksum, f32_bits(q3.min_pair_dist));
    checksum = fnv1a64_u32(checksum, f32_bits(q3.mean_nn_dist));
    for (size_t i = 0; i < r3.count; i += 4) {
        checksum = fnv1a64_u32(checksum, f32_bits(r3.samples[i].x));
        checksum = fnv1a64_u32(checksum, f32_bits(r3.samples[i].y));
        checksum = fnv1a64_u32(checksum, f32_bits(r3.samples[i].z));
    }
    glorp_free(r3.samples);

    return checksum;
}
