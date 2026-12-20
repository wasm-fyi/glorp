#include "mitchell.hpp"
#include "glorp_shim.h"

static inline uint64_t mix_f64(uint64_t h, double v) {
    int64_t q = static_cast<int64_t>(v * 1000000.0);
    return glorp_fnv1a64_u64(h, static_cast<uint64_t>(q));
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t acc = glorp_fnv1a64_init();

    // 1. Progressive 2D uniform blue-noise set (512 samples, linear ramp up to 32 candidates)
    BlueNoiseStats s1 = generate_mitchell_2d_toroidal(512, 2, 32, 1, false, 0xA17C0001ULL);
    if (s1.packing_ratio < 0.35 || s1.min_nn_dist <= 0.0) return 0xDEAD0001ULL;
    acc = glorp_fnv1a64_u64(acc, s1.sample_hash);
    acc = mix_f64(acc, s1.min_nn_dist);
    acc = mix_f64(acc, s1.mean_nn_dist);
    acc = mix_f64(acc, s1.packing_ratio);
    acc = mix_f64(acc, s1.grid_discrepancy);

    // 2. High-quality 2D blue-noise set (256 samples, up to 48 candidates)
    BlueNoiseStats s2 = generate_mitchell_2d_toroidal(256, 4, 48, 2, false, 0xB28D0002ULL);
    if (s2.packing_ratio < 0.40) return 0xDEAD0002ULL;
    acc = glorp_fnv1a64_u64(acc, s2.sample_hash);
    acc = mix_f64(acc, s2.min_nn_dist);
    acc = mix_f64(acc, s2.grid_discrepancy);

    // 3. Importance-weighted 2D adaptive stippling blue-noise set (300 samples)
    BlueNoiseStats s3 = generate_mitchell_2d_toroidal(300, 4, 24, 1, true, 0xC39E0003ULL);
    if (s3.min_nn_dist <= 0.0) return 0xDEAD0003ULL;
    acc = glorp_fnv1a64_u64(acc, s3.sample_hash);
    acc = mix_f64(acc, s3.mean_nn_dist);
    acc = mix_f64(acc, s3.grid_discrepancy);

    // 4. Progressive 3D toroidal blue-noise set (192 samples)
    BlueNoiseStats s4 = generate_mitchell_3d_toroidal(192, 24, 0xD4AF0004ULL);
    if (s4.min_nn_dist <= 0.0) return 0xDEAD0004ULL;
    acc = glorp_fnv1a64_u64(acc, s4.sample_hash);
    acc = mix_f64(acc, s4.min_nn_dist);
    acc = mix_f64(acc, s4.mean_nn_dist);
    acc = mix_f64(acc, s4.packing_ratio);

    return acc;
}
