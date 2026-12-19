#ifndef GMM_HPP
#define GMM_HPP

#include "glorp_shim.h"
#include <stddef.h>
#include <stdint.h>

template <typename T>
struct ArenaBuf {
    T *data;
    int32_t len;

    static ArenaBuf<T> alloc(int32_t n) {
        ArenaBuf<T> b;
        b.len = n;
        b.data = static_cast<T *>(glorp_calloc(static_cast<size_t>(n > 0 ? n : 1), sizeof(T)));
        return b;
    }

    inline T &operator[](int32_t i) { return data[i]; }
    inline const T &operator[](int32_t i) const { return data[i]; }
};

struct Dataset {
    int32_t N;
    int32_t D;
    ArenaBuf<double> X; // [N * D]

    inline const double *row(int32_t n) const { return &X.data[n * D]; }
    inline double *row_mut(int32_t n) { return &X.data[n * D]; }
};

struct GmmModel {
    int32_t K;
    int32_t D;
    double reg_eps;
    ArenaBuf<double> weights;  // [K]
    ArenaBuf<double> means;    // [K * D]
    ArenaBuf<double> cov;      // [K * D * D]
    ArenaBuf<double> chol_L;   // [K * D * D]
    ArenaBuf<double> log_det;  // [K]
};

struct EmStats {
    double log_likelihood;
    double init_log_likelihood;
    double bic;
    int32_t iters;
    uint64_t resp_hash;
    uint64_t param_hash;
};

/* linalg.cpp */
bool cholesky_decompose(const double *A, double *L, int32_t D, double reg_eps, double *out_log_det);
double mahalanobis_sq(const double *x, const double *mu, const double *L, int32_t D, double *scratch_z);
double log_sum_exp(const double *vals, int32_t K);
void accum_weighted_outer(double *cov_k, const double *diff, double gamma, int32_t D);

/* em.cpp */
GmmModel gmm_init_kmeanspp(const Dataset &ds, int32_t K, double reg_eps, uint64_t seed);
EmStats gmm_fit_em(GmmModel &model, const Dataset &ds, int32_t max_iters, double tol);

#endif
