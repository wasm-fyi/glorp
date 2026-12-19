#include "glorp_shim.h"
#include "gjk.h"
#include "hull.h"
#include "vec_simd.h"
#include <math.h>

uint64_t benchmark(void) {
    glorp_heap_reset();

    const int32_t num_hulls = 14;
    ConvexHull *hulls[14];
    uint64_t seed = 0x517CC1B727220A95ULL;

    for (int32_t i = 0; i < num_hulls; i++) {
        if ((i & 1) == 0) {
            int32_t nv = 28 + (i * 5) % 36;
            hulls[i] = hull_make_sphere_poly(
                nv,
                0.7f + 0.15f * (float)(i % 3),
                0.6f + 0.2f * (float)((i + 1) % 3),
                0.8f + 0.1f * (float)((i + 2) % 3),
                seed ^ (uint64_t)(i * 131)
            );
        } else {
            int32_t sides = 6 + (i % 5) * 2;
            hulls[i] = hull_make_prism(
                sides,
                0.75f + 0.1f * (float)(i % 4),
                0.65f + 0.12f * (float)(i % 3),
                seed ^ (uint64_t)(i * 257)
            );
        }
    }

    uint64_t hash = glorp_fnv1a64_init();
    int32_t colliding_count = 0;
    int32_t separated_count = 0;

    for (int32_t round = 0; round < 3; round++) {
        for (int32_t i = 0; i < num_hulls; i++) {
            float ang = 0.41f * (float)i + 0.73f * (float)round;
            float ring_r = (round == 0) ? 3.2f : (round == 1 ? 1.85f : 1.05f);
            float tx = ring_r * cosf(ang);
            float ty = 0.45f * sinf(ang * 1.7f + (float)round);
            float tz = ring_r * sinf(ang);
            hull_set_pose(
                hulls[i],
                ang * 0.9f,
                0.35f * (float)(i - 6),
                -0.25f * (float)(i + round),
                tx, ty, tz
            );
        }

        for (int32_t i = 0; i < num_hulls; i++) {
            for (int32_t j = i + 1; j < num_hulls; j++) {
                GjkResult r = gjk_distance(hulls[i], hulls[j]);
                if (r.colliding) {
                    colliding_count++;
                } else {
                    separated_count++;
                    /* Verify separating-plane condition with exact support */
                    v128_t sep = v3_sub(r.witness_b, r.witness_a);
                    float sep_len = sqrtf(v3_norm2(sep));
                    if (fabsf(sep_len - r.distance) > 1e-3f) {
                        return 0xDEAD0001ULL;
                    }
                    if (r.distance > 1e-2f) {
                        v128_t sup_a = hull_support_exact(hulls[i], sep, NULL);
                        v128_t sup_b = hull_support_exact(hulls[j], v3_neg(sep), NULL);
                        float gap_a = v3_dot(sep, v3_sub(sup_a, r.witness_a));
                        float gap_b = v3_dot(sep, v3_sub(r.witness_b, sup_b));
                        if (gap_a > 5e-2f * r.distance + 5e-3f ||
                            gap_b > 5e-2f * r.distance + 5e-3f) {
                            return 0xDEAD0002ULL;
                        }
                    }
                }
                v128_t metric = v3_make(r.distance, (float)r.iterations, (float)r.colliding);
                hash = v3_quantize_hash(hash, metric, 1000.0f);
                hash = v3_quantize_hash(hash, r.witness_a, 1000.0f);
                hash = v3_quantize_hash(hash, r.witness_b, 1000.0f);
            }
        }
    }

    hash = glorp_fnv1a64_u64(hash, (uint64_t)colliding_count);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)separated_count);
    return hash;
}
