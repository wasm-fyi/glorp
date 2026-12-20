#ifndef GLORP_SCHUR_BALANCE_HPP
#define GLORP_SCHUR_BALANCE_HPP

#include "matrix.hpp"

namespace schur {

struct BalanceResult {
    int n = 0;
    int ilo = 0;
    int ihi = 0;
    int n_perms = 0;
    int n_scales = 0;
    double* scale = nullptr;

    BalanceResult() = default;
    explicit BalanceResult(int dim) : n(dim), ilo(0), ihi(dim - 1) {
        scale = static_cast<double*>(glorp_malloc(static_cast<size_t>(dim) * sizeof(double)));
        for (int i = 0; i < dim; ++i) scale[i] = 1.0;
    }
    ~BalanceResult() {
        if (scale) glorp_free(scale);
    }
    BalanceResult(const BalanceResult&) = delete;
    BalanceResult& operator=(const BalanceResult&) = delete;
    BalanceResult(BalanceResult&& o) noexcept
        : n(o.n), ilo(o.ilo), ihi(o.ihi), n_perms(o.n_perms), n_scales(o.n_scales), scale(o.scale) {
        o.scale = nullptr;
    }
};

/*
 * Parlett-Reinsch matrix balancing (LAPACK DGEBAL).
 *  do_permute: isolate eigenvalues by similarity permutations into [0..ilo-1] & [ihi+1..n-1]
 *  do_scale:   apply exact power-of-2 diagonal similarity scaling on active block [ilo..ihi]
 */
BalanceResult balance_matrix(DenseMatrix& A, bool do_permute, bool do_scale);

/*
 * Back-transform right vectors Z <- P * D * Z (LAPACK DGEBAK).
 */
void backtransform_vectors(const BalanceResult& bal, bool scaled, DenseMatrix& Z);

} /* namespace schur */

#endif /* GLORP_SCHUR_BALANCE_HPP */
