#ifndef GLORP_SCHUR_FRANCIS_QR_HPP
#define GLORP_SCHUR_FRANCIS_QR_HPP

#include "matrix.hpp"

namespace schur {

struct SchurStats {
    int total_iters = 0;
    int exceptional_shifts = 0;
    int deflations_1x1 = 0;
    int deflations_2x2 = 0;
    int bulge_steps = 0;
    bool converged = true;
};

/*
 * Standardizes a 2x2 real matrix [a b; c d] into canonical real Schur form
 * via an orthogonal similarity Givens rotation [cs -sn; sn cs]:
 *   - Either c == 0 (real eigenvalues rt1r, rt2r; rt1i = rt2i = 0)
 *   - Or a == d and b*c < 0 (complex conjugate pair rt1r +/- i*rt1i).
 * Mirrors LAPACK DLANV2.
 */
void dlanv2_standardize(
    double& a, double& b, double& c, double& d,
    double& rt1r, double& rt1i, double& rt2r, double& rt2i,
    double& cs, double& sn
);

/*
 * Implicit Francis double-shift QR algorithm on upper Hessenberg matrix T
 * active in [ilo..ihi], accumulating orthogonal Schur vectors into Z.
 * Mirrors LAPACK DLAHQR / DHSEQR.
 */
void francis_double_shift_qr(
    DenseMatrix& T,
    DenseMatrix& Z,
    int ilo,
    int ihi,
    SchurStats& stats
);

} /* namespace schur */

#endif /* GLORP_SCHUR_FRANCIS_QR_HPP */
