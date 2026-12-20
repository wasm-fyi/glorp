#include "mitchell.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <stdlib.h>

static inline double rand_unit01(uint64_t *rng) {
    uint64_t u = glorp_splitmix64(rng) >> 11;
    return static_cast<double>(u) * (1.0 / 9007199254740992.0);
}

static inline double toroidal_delta(double a, double b) {
    double d = fabs(a - b);
    if (d > 0.5) d = 1.0 - d;
    return d;
}

static inline double dist2_toroidal_2d(const Sample2D &a, const Sample2D &b) {
    double dx = toroidal_delta(a.x, b.x);
    double dy = toroidal_delta(a.y, b.y);
    return dx * dx + dy * dy;
}

static inline double dist2_toroidal_3d(const Sample3D &a, const Sample3D &b) {
    double dx = toroidal_delta(a.x, b.x);
    double dy = toroidal_delta(a.y, b.y);
    double dz = toroidal_delta(a.z, b.z);
    return dx * dx + dy * dy + dz * dz;
}

static inline double density_weight(double x, double y) {
    double cx = x - 0.5;
    double cy = y - 0.5;
    double r2 = cx * cx + cy * cy;
    // Higher target density near center ring, lower in corners
    return 0.65 + 0.75 * exp(-8.0 * r2);
}

static inline uint64_t mix_quantized(uint64_t h, double v) {
    int64_t q = static_cast<int64_t>(floor(v * 1000000.0 + 0.5));
    return glorp_fnv1a64_u64(h, static_cast<uint64_t>(q));
}

BlueNoiseStats generate_mitchell_2d_toroidal(
    size_t count,
    size_t min_candidates,
    size_t max_candidates,
    size_t candidate_slope,
    bool importance_weighted,
    uint64_t seed
) {
    Sample2D *samples = static_cast<Sample2D *>(glorp_malloc(count * sizeof(Sample2D)));
    uint64_t rng = seed;

    for (size_t i = 0; i < count; i++) {
        if (i == 0) {
            samples[0] = {rand_unit01(&rng), rand_unit01(&rng)};
            continue;
        }

        size_t k = i * candidate_slope + min_candidates;
        if (k > max_candidates) k = max_candidates;

        Sample2D best_cand{0.0, 0.0};
        double best_score = -1.0;

        for (size_t c = 0; c < k; c++) {
            Sample2D cand{rand_unit01(&rng), rand_unit01(&rng)};
            double min_d2 = 1e30;

            // Incremental nearest-neighbor distance loop over already accepted samples
            for (size_t j = 0; j < i; j++) {
                double d2 = dist2_toroidal_2d(cand, samples[j]);
                if (d2 < min_d2) {
                    min_d2 = d2;
                    // Early exit if already worse than current best (for unweighted mode)
                    if (!importance_weighted && min_d2 <= best_score) {
                        break;
                    }
                }
            }

            double score = min_d2;
            if (importance_weighted) {
                double w = density_weight(cand.x, cand.y);
                score = min_d2 * w * w;
            }

            if (score > best_score) {
                best_score = score;
                best_cand = cand;
            }
        }
        samples[i] = best_cand;
    }

    // Evaluate nearest-neighbor distribution and 8x8 stratification uniformity
    double min_nn2 = 1e30;
    double sum_nn = 0.0;
    constexpr int GRID = 8;
    int bins[GRID * GRID];
    for (int b = 0; b < GRID * GRID; b++) bins[b] = 0;

    uint64_t h = glorp_fnv1a64_init();
    for (size_t i = 0; i < count; i++) {
        double nn2 = 1e30;
        for (size_t j = 0; j < count; j++) {
            if (i == j) continue;
            double d2 = dist2_toroidal_2d(samples[i], samples[j]);
            if (d2 < nn2) nn2 = d2;
        }
        if (nn2 < min_nn2) min_nn2 = nn2;
        sum_nn += sqrt(nn2);

        int gx = static_cast<int>(floor(samples[i].x * GRID));
        int gy = static_cast<int>(floor(samples[i].y * GRID));
        if (gx >= GRID) gx = GRID - 1;
        if (gy >= GRID) gy = GRID - 1;
        bins[gy * GRID + gx]++;

        h = mix_quantized(h, samples[i].x);
        h = mix_quantized(h, samples[i].y);
    }

    double expected = static_cast<double>(count) / static_cast<double>(GRID * GRID);
    double chi2 = 0.0;
    for (int b = 0; b < GRID * GRID; b++) {
        double diff = static_cast<double>(bins[b]) - expected;
        chi2 += (diff * diff) / expected;
    }

    double min_nn = sqrt(min_nn2);
    double mean_nn = sum_nn / static_cast<double>(count);
    double hex_max_dist = sqrt(2.0 / (sqrt(3.0) * static_cast<double>(count)));

    BlueNoiseStats st{};
    st.min_nn_dist = min_nn;
    st.mean_nn_dist = mean_nn;
    st.packing_ratio = min_nn / hex_max_dist;
    st.grid_discrepancy = chi2;
    st.sample_hash = h;
    return st;
}

BlueNoiseStats generate_mitchell_3d_toroidal(
    size_t count,
    size_t candidates_per_step,
    uint64_t seed
) {
    Sample3D *samples = static_cast<Sample3D *>(glorp_malloc(count * sizeof(Sample3D)));
    uint64_t rng = seed;

    for (size_t i = 0; i < count; i++) {
        if (i == 0) {
            samples[0] = {rand_unit01(&rng), rand_unit01(&rng), rand_unit01(&rng)};
            continue;
        }

        size_t k = i / 4 + 4;
        if (k > candidates_per_step) k = candidates_per_step;

        Sample3D best_cand{0.0, 0.0, 0.0};
        double best_d2 = -1.0;

        for (size_t c = 0; c < k; c++) {
            Sample3D cand{rand_unit01(&rng), rand_unit01(&rng), rand_unit01(&rng)};
            double min_d2 = 1e30;
            for (size_t j = 0; j < i; j++) {
                double d2 = dist2_toroidal_3d(cand, samples[j]);
                if (d2 < min_d2) {
                    min_d2 = d2;
                    if (min_d2 <= best_d2) break;
                }
            }
            if (min_d2 > best_d2) {
                best_d2 = min_d2;
                best_cand = cand;
            }
        }
        samples[i] = best_cand;
    }

    double min_nn2 = 1e30;
    double sum_nn = 0.0;
    uint64_t h = glorp_fnv1a64_init();

    for (size_t i = 0; i < count; i++) {
        double nn2 = 1e30;
        for (size_t j = 0; j < count; j++) {
            if (i == j) continue;
            double d2 = dist2_toroidal_3d(samples[i], samples[j]);
            if (d2 < nn2) nn2 = d2;
        }
        if (nn2 < min_nn2) min_nn2 = nn2;
        sum_nn += sqrt(nn2);

        h = mix_quantized(h, samples[i].x);
        h = mix_quantized(h, samples[i].y);
        h = mix_quantized(h, samples[i].z);
    }

    double min_nn = sqrt(min_nn2);
    double mean_nn = sum_nn / static_cast<double>(count);

    BlueNoiseStats st{};
    st.min_nn_dist = min_nn;
    st.mean_nn_dist = mean_nn;
    // Use pow(count, 1/3) via deterministic log/exp
    st.packing_ratio = min_nn * pow(static_cast<double>(count), 1.0 / 3.0);
    st.grid_discrepancy = 0.0;
    st.sample_hash = h;
    return st;
}
