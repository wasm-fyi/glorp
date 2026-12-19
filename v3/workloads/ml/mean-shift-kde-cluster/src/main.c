#include "meanshift.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

static void synthesize_gmm_8d(float *points, int32_t n, uint64_t seed) {
    const int32_t num_centers = 8;
    float centers[8][MS_DIM];

    uint64_t rng = seed;
    for (int32_t c = 0; c < num_centers; c++) {
        for (int32_t d = 0; d < MS_DIM; d++) {
            float u = (float)((glorp_splitmix64(&rng) >> 40) & 0xFFFFu) / 65535.0f - 0.5f;
            centers[c][d] = 2.6f * sinf(0.95f * (float)(c + 1) + 0.61f * (float)(d + 1)) + 0.8f * u;
        }
    }

    for (int32_t i = 0; i < n; i++) {
        int32_t c = i % num_centers;
        float spread = 0.28f + 0.04f * (float)(c & 3);
        for (int32_t d = 0; d < MS_DIM; d += 2) {
            float u1 = ((float)((glorp_splitmix64(&rng) >> 40) & 0xFFFFu) + 1.0f) / 65537.0f;
            float u2 = (float)((glorp_splitmix64(&rng) >> 40) & 0xFFFFu) / 65536.0f;
            float r = sqrtf(-2.0f * logf(u1));
            float ang = 6.2831853f * u2;
            points[i * MS_DIM + d] = centers[c][d] + spread * r * cosf(ang);
            points[i * MS_DIM + d + 1] = centers[c][d + 1] + spread * r * sinf(ang);
        }
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    float *points = (float *)glorp_malloc((size_t)MS_NUM_POINTS * MS_DIM * sizeof(float));
    synthesize_gmm_8d(points, MS_NUM_POINTS, 0x4D45414E53484654ULL);

    PointSet pts = { .points = points, .n = MS_NUM_POINTS };
    SpatialGridHash *grid = (SpatialGridHash *)glorp_malloc(sizeof(SpatialGridHash));
    MeanShiftResult *res = (MeanShiftResult *)glorp_malloc(sizeof(MeanShiftResult));

    const float bandwidths[2] = { 0.90f, 1.20f };
    uint64_t digest = glorp_fnv1a64_init();

    for (int32_t b = 0; b < 2; b++) {
        float bw = bandwidths[b];
        float cell_sz = bw * 3.0f;
        grid_hash_build(grid, pts.points, pts.n, cell_sz);
        meanshift_cluster(&pts, grid, bw, bw * 0.55f, 24, res);

        digest = glorp_fnv1a64_u64(digest, (uint64_t)res->num_modes);
        digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)(res->avg_log_density * 1000.0f));
        digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)(res->mean_shift_steps * 1000.0f));

        digest = glorp_fnv1a64_u64(
            digest,
            XXH64(res->labels, (size_t)pts.n * sizeof(int32_t), 0x1001ULL + (uint64_t)b)
        );
        int32_t q_modes[MS_NUM_POINTS * MS_DIM];
        int32_t count = res->num_modes * MS_DIM;
        for (int32_t k = 0; k < count; k++) {
            q_modes[k] = (int32_t)floorf(res->modes[k] * 1000.0f + 0.5f);
        }
        digest = glorp_fnv1a64_u64(
            digest,
            XXH64(q_modes, (size_t)count * sizeof(int32_t), 0x2002ULL + (uint64_t)b)
        );
    }

    return digest;
}
