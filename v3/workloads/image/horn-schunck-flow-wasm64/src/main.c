#include "flow.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    HSContext ctx;
    ctx.i0     = (float *)glorp_malloc(HS_N * sizeof(float));
    ctx.i1     = (float *)glorp_malloc(HS_N * sizeof(float));
    ctx.ex     = (float *)glorp_malloc(HS_N * sizeof(float));
    ctx.ey     = (float *)glorp_malloc(HS_N * sizeof(float));
    ctx.et     = (float *)glorp_malloc(HS_N * sizeof(float));
    ctx.u      = (float *)glorp_malloc(HS_N * sizeof(float));
    ctx.v      = (float *)glorp_malloc(HS_N * sizeof(float));
    ctx.u_next = (float *)glorp_malloc(HS_N * sizeof(float));
    ctx.v_next = (float *)glorp_malloc(HS_N * sizeof(float));
    ctx.gt_u   = (float *)glorp_malloc(HS_N * sizeof(float));
    ctx.gt_v   = (float *)glorp_malloc(HS_N * sizeof(float));
    ctx.q_uv   = (int32_t *)glorp_malloc((size_t)(2 * HS_N) * sizeof(int32_t));

    uint64_t acc = 14695981039346656037ULL;

    hs_generate_sequence(&ctx, 0u);
    hs_compute_derivatives_simd(&ctx);
    hs_solve_simd(&ctx, 18.0f, 64);
    acc = glorp_fnv1a64_u64(acc, hs_evaluate_and_hash(&ctx));

    hs_generate_sequence(&ctx, 1u);
    hs_compute_derivatives_simd(&ctx);
    hs_solve_simd(&ctx, 26.0f, 64);
    acc = glorp_fnv1a64_u64(acc, hs_evaluate_and_hash(&ctx));

    return acc;
}
