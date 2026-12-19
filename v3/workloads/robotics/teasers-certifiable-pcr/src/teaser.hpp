#ifndef TEASER_SOLVER_HPP
#define TEASER_SOLVER_HPP

#include "pcr_math.hpp"

namespace teaser {

static constexpr int32_t MAX_CORR = 160;

struct PcrProblem {
    int32_t n;
    int32_t n_true_inliers;
    Vec3 src[MAX_CORR];
    Vec3 dst[MAX_CORR];
    double noise_bound;
    double true_scale;
    Mat3 true_rot;
    Vec3 true_trans;
};

struct PcrResult {
    double est_scale;
    Mat3 est_rot;
    Vec3 est_trans;
    int32_t max_clique_size;
    int32_t gnc_iters;
    double rot_err_deg;
    double trans_err;
    double scale_err;
    uint64_t gc_digest;
};

void generate_pcr_problem(PcrProblem &prob, double scale, Vec3 axis, double angle, Vec3 trans,
                          int32_t n_total, int32_t n_inliers, uint64_t seed);

double estimate_scale_adaptive_voting(const PcrProblem &prob);
int32_t find_max_clique_pmc(const PcrProblem &prob, double scale_est, int32_t *clique_out, uint64_t *gc_digest_out);
void estimate_rotation_gnc_tls(const Vec3 *src, const Vec3 *dst, int32_t n, double scale_est,
                             double noise_bound, Mat3 &R_out, int32_t &iters_out);
Vec3 estimate_translation_voting(const Vec3 *src, const Vec3 *dst, int32_t n,
                                 double scale_est, const Mat3 &R, double noise_bound);

} // namespace teaser

extern "C" {
void gc_pmc_reset(void);
void gc_pmc_load_graph(int32_t n, const uint8_t *adj_mat, const int32_t *cores, const int32_t *clique, int32_t k);
uint64_t gc_pmc_verify_clique(void);
}

#endif
