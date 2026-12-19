#include "teaser.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

namespace teaser {

static PcrResult solve_pcr(const PcrProblem &prob) {
    PcrResult res{};
    res.est_scale = estimate_scale_adaptive_voting(prob);

    int32_t clique[MAX_CORR];
    res.max_clique_size = find_max_clique_pmc(prob, res.est_scale, clique, &res.gc_digest);

    Vec3 *in_src = (Vec3 *)glorp_malloc((size_t)res.max_clique_size * sizeof(Vec3));
    Vec3 *in_dst = (Vec3 *)glorp_malloc((size_t)res.max_clique_size * sizeof(Vec3));
    for (int32_t i = 0; i < res.max_clique_size; i++) {
        in_src[i] = prob.src[clique[i]];
        in_dst[i] = prob.dst[clique[i]];
    }

    estimate_rotation_gnc_tls(in_src, in_dst, res.max_clique_size, res.est_scale,
                              prob.noise_bound, res.est_rot, res.gnc_iters);
    res.est_trans = estimate_translation_voting(in_src, in_dst, res.max_clique_size,
                                                res.est_scale, res.est_rot, prob.noise_bound);

    /* Compute rotation geodesic error (deg), translation error, scale error */
    double tr = 0.0;
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 3; c++) {
            tr += res.est_rot.m[r * 3 + c] * prob.true_rot.m[r * 3 + c];
        }
    }
    double cos_ang = 0.5 * (tr - 1.0);
    if (cos_ang > 1.0) cos_ang = 1.0;
    if (cos_ang < -1.0) cos_ang = -1.0;
    double rad = atan2(sqrt(1.0 - cos_ang * cos_ang), cos_ang);
    res.rot_err_deg = rad * (180.0 / 3.14159265358979323846);
    res.trans_err = v_norm(v_sub(res.est_trans, prob.true_trans));
    res.scale_err = fabs(res.est_scale - prob.true_scale);

    glorp_free(in_src);
    glorp_free(in_dst);
    return res;
}

} // namespace teaser

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = 0x4606ULL;
    const double scales[2] = {1.35, 0.82};
    const teaser::Vec3 axes[2] = {{0.3, 0.8, 0.5}, {-0.6, 0.4, 0.7}};
    const double angles[2] = {1.15, 2.05};
    const teaser::Vec3 trans[2] = {{2.4, -1.7, 3.1}, {-3.2, 1.9, -1.4}};

    teaser::PcrProblem *prob = (teaser::PcrProblem *)glorp_malloc(sizeof(teaser::PcrProblem));
    for (int run = 0; run < 2; run++) {
        gc_pmc_reset();
        teaser::generate_pcr_problem(*prob, scales[run], axes[run], angles[run], trans[run],
                                     150, 16, 0x46060000ULL + (uint64_t)run * 4219ULL);
        teaser::PcrResult r = teaser::solve_pcr(*prob);
        uint64_t rec[8] = {
            (uint64_t)r.max_clique_size,
            (uint64_t)r.gnc_iters,
            (uint64_t)(r.est_scale * 100000.0),
            (uint64_t)(r.rot_err_deg * 10000.0),
            (uint64_t)(r.trans_err * 10000.0),
            (uint64_t)(r.scale_err * 100000.0),
            r.gc_digest,
            (uint64_t)((r.est_trans.x + 100.0) * 1000.0)
        };
        h = XXH64(rec, sizeof(rec), h);
    }
    return h;
}
