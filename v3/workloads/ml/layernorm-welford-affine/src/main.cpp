#include "layernorm.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

extern "C" {

uint64_t benchmark(void) {
    glorp_heap_reset();

    const int32_t batch = 16;
    const int32_t seq = 32;
    const int32_t rows = batch * seq; // 512 token vectors
    const int32_t dim = 256;
    const size_t total_elems = (size_t)rows * (size_t)dim;

    float *x = (float *)glorp_malloc(total_elems * sizeof(float));
    float *y = (float *)glorp_malloc(total_elems * sizeof(float));
    float *gamma = (float *)glorp_malloc((size_t)dim * sizeof(float));
    float *beta = (float *)glorp_malloc((size_t)dim * sizeof(float));

    for (int32_t d = 0; d < dim; d++) {
        gamma[d] = 0.90f + 0.002f * (float)(d % 64);
        beta[d] = -0.10f + 0.005f * (float)((d * 3) % 40);
    }

    uint64_t rng = 0x51A7E123456789ABULL;
    for (int32_t r = 0; r < rows; r++) {
        float row_shift = ((float)(r % 19) - 9.0f) * 0.7f;
        float row_scale = 0.4f + 0.15f * (float)(r & 7);
        for (int32_t d = 0; d < dim; d++) {
            float u = (float)((glorp_splitmix64(&rng) >> 40) & 0xFFFFu) / 65535.0f - 0.5f;
            float wave = sinf(0.11f * (float)(r + 1) + 0.23f * (float)(d + 1));
            x[(size_t)r * (size_t)dim + (size_t)d] = row_shift + row_scale * (wave + 0.5f * u);
        }
    }
    // Inject one NaN row to exercise Wasm 3.0 try_table/throw recovery cleanly
    x[(size_t)17 * (size_t)dim + 12] = NAN;

    uint64_t digest = glorp_fnv1a64_init();
    layernorm_welford_batch(x, y, gamma, beta, rows, dim, 1e-5f, &digest);

    int64_t *q = (int64_t *)glorp_malloc(total_elems * sizeof(int64_t));
    for (size_t i = 0; i < total_elems; i++) {
        q[i] = (int64_t)(y[i] * 10000.0f);
    }
    digest = glorp_fnv1a64_u64(digest, XXH64(q, total_elems * sizeof(int64_t), 0x99887766ULL));
    return digest;
}

} // extern "C"
