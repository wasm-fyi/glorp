#ifndef JACOBI_SVD_HPP
#define JACOBI_SVD_HPP

#include <stddef.h>
#include <stdint.h>

struct ColMatrix {
    size_t rows = 0;
    size_t cols = 0;
    size_t ld   = 0; /* padded column stride (even for 16-byte SIMD alignment) */
    double *data = nullptr;

    static ColMatrix create(size_t r, size_t c);
    inline double &operator()(size_t r, size_t c) { return data[c * ld + r]; }
    inline double operator()(size_t r, size_t c) const { return data[c * ld + r]; }
    inline double *col_ptr(size_t c) { return data + c * ld; }
    inline const double *col_ptr(size_t c) const { return data + c * ld; }
};

struct JacobiSvdResult {
    ColMatrix u;     /* m x n left singular vectors (column-major) */
    ColMatrix v;     /* n x n right singular vectors (column-major) */
    double *sigma;   /* length n singular values sorted descending */
    int sweeps;
    int rotations;
};

/* Computes thin SVD A = U * diag(sigma) * V^T for m >= n using cyclic one-sided Jacobi. */
JacobiSvdResult compute_one_sided_jacobi_svd(const ColMatrix &a, int max_sweeps, double tol);

/* Measures ||A - U * diag(sigma) * V^T||_F / ||A||_F and orthogonality defects. */
void verify_svd_accuracy(const ColMatrix &a, const JacobiSvdResult &res,
                         double &rel_recon_err, double &u_ortho_err, double &v_ortho_err);

#endif /* JACOBI_SVD_HPP */
