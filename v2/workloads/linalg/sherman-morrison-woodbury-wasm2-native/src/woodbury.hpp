#pragma once

#include <stddef.h>
#include <stdint.h>

namespace smw {

struct DenseLU {
    size_t n;
    double *lu;     // n x n row-major combined L\U
    int32_t *piv;   // n pivot indices

    bool factor(const double *a, size_t dim);
    void solve_vec(const double *b, double *x) const;
    void invert(double *a_inv) const;
};

/// Solves (A + U * C * V) * x = b using pre-factored A (DenseLU) and a k x k capacitance system.
/// U: n x k (row-major), C: k x k (row-major), V: k x n (row-major), b: n, x: n.
bool woodbury_solve(
    const DenseLU &base_lu,
    const double *u,
    const double *c,
    const double *v,
    size_t k,
    const double *b,
    double *x);

/// Applies rank-1 Sherman-Morrison update in-place to A_inv:
/// A_inv <- A_inv - (A_inv * u * v^T * A_inv) / (1 + v^T * A_inv * u)
bool sherman_morrison_update(
    double *a_inv,
    size_t n,
    const double *u,
    const double *v,
    double *work_au,
    double *work_va);

/// Computes relative residual ||(A + U*C*V)*x - b||_2 / ||b||_2
double perturbed_residual(
    const double *a,
    const double *u,
    const double *c,
    const double *v,
    size_t n,
    size_t k,
    const double *x,
    const double *b);

} // namespace smw
