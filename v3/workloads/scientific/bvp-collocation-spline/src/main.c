#include "bvp.h"
#include "xxhash.h"

static inline int64_t qround(double v) {
    return (int64_t)(v >= 0.0 ? (v + 0.5) : (v - 0.5));
}

static uint64_t hash_bvp_solution(const GaussCollocRule *rule, const BvpSolution *sol, uint64_t seed) {
    int64_t samples[40];
    int n = 0;
    /* Sample converged B-spline / collocation polynomial at 11 Chebyshev/uniform points */
    for (int k = 0; k <= 10; k++) {
        double xq = 0.1 * (double)k;
        double du = 0.0;
        double u = bvp_eval_spline_at(rule, sol, xq, &du);
        samples[n++] = qround(u * 1e9);
        samples[n++] = qround(du * 1e8);
    }
    samples[n++] = (int64_t)sol->N;
    samples[n++] = (int64_t)sol->newton_iters;
    samples[n++] = (int64_t)sol->abd_fp;
    samples[n++] = (int64_t)(sol->residual_norm < 1e-8 ? 1 : 0);
    return XXH64(samples, (size_t)n * sizeof(int64_t), seed);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    GaussCollocRule *rule = (GaussCollocRule *)glorp_malloc(sizeof(GaussCollocRule));
    BvpSolution *sol = (BvpSolution *)glorp_malloc(sizeof(BvpSolution));
    ABDSystem *abd = (ABDSystem *)glorp_malloc(sizeof(ABDSystem));
    gauss_init_rule(rule);

    uint64_t acc = glorp_fnv1a64_init();

    /* Problem 1: Bratu's nonlinear BVP u'' + lambda * exp(u) = 0 with continuation & mesh refinement */
    BvpProblem bratu = { BVP_BRATU, 1.0, 0.0, 0.0 };
    bvp_init_uniform_mesh(sol, 16, &bratu);
    const double bratu_lambdas[3] = { 1.0, 2.5, 3.4 };
    const int32_t bratu_meshes[3] = { 16, 32, 64 };
    for (int stage = 0; stage < 3; stage++) {
        bratu.param = bratu_lambdas[stage];
        if (stage > 0) bvp_refine_mesh(sol, bratu_meshes[stage], rule);
        bvp_newton_solve(rule, &bratu, sol, abd, 24);
        acc = glorp_fnv1a64_u64(acc, hash_bvp_solution(rule, sol, (uint64_t)(10 + stage)));
    }

    /* Problem 2: Troesch's stiff boundary-layer BVP u'' = mu * sinh(mu * u) */
    BvpProblem troesch = { BVP_TROESCH, 1.0, 0.0, 1.0 };
    bvp_init_uniform_mesh(sol, 20, &troesch);
    const double troesch_mus[4] = { 1.0, 2.5, 4.0, 5.0 };
    const int32_t troesch_meshes[4] = { 20, 32, 56, 80 };
    for (int stage = 0; stage < 4; stage++) {
        troesch.param = troesch_mus[stage];
        if (stage > 0) bvp_refine_mesh(sol, troesch_meshes[stage], rule);
        bvp_newton_solve(rule, &troesch, sol, abd, 28);
        acc = glorp_fnv1a64_u64(acc, hash_bvp_solution(rule, sol, (uint64_t)(20 + stage)));
    }

    return acc;
}
