#ifndef NESTED_SAMPLING_LINALG_HPP
#define NESTED_SAMPLING_LINALG_HPP

namespace ns {

static constexpr int MAX_DIM = 10;

// Computes sample mean and covariance of N points of dimension d.
void compute_mean_cov(int n, int d, const double* pts, double* mean, double* cov);

// Cholesky decomposition C = L * L^T (lower triangular stored in L, row-major d x d).
// Applies adaptive diagonal jitter if needed. Returns true on success.
bool cholesky_decomp(int d, const double* cov, double* L);

// Computes log(|C|) = 2 * sum_i log(L_ii).
double cholesky_log_det(int d, const double* L);

// Solves L * y = b (forward substitution) and returns ||L^{-1} b||^2.
double mahalanobis_sq_from_cholesky(int d, const double* L, const double* diff);

// Applies y = L * x where L is lower triangular d x d.
void cholesky_mul_vec(int d, const double* L, const double* x, double* y);

// Symmetric Jacobi eigensolver: returns dominant eigenvector v_max and eigenvalues.
void symmetric_dominant_eigenvector(int d, const double* A, double* v_max, double* eigvals);

// Numerically stable log(exp(a) + exp(b))
double logsumexp2(double a, double b);

// Log of unit d-ball volume: pi^(d/2) / Gamma(d/2 + 1)
double log_unit_ball_volume(int d);

} // namespace ns

#endif
