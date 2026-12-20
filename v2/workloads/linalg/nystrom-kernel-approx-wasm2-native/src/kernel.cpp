#include "kernel.hpp"
#include <math.h>

namespace nystrom {

static double rand_signed(uint64_t* rng) {
    uint64_t u = glorp_splitmix64(rng) >> 11;
    return 2.0 * (static_cast<double>(u) * (1.0 / 9007199254740992.0)) - 1.0;
}

DenseMatrix generate_point_cloud(size_t n, size_t d, size_t clusters, uint64_t* rng) {
    DenseMatrix centers(clusters, d);
    for (size_t c = 0; c < clusters; ++c) {
        for (size_t j = 0; j < d; ++j) {
            centers(c, j) = 2.2 * rand_signed(rng);
        }
    }

    DenseMatrix X(n, d);
    for (size_t i = 0; i < n; ++i) {
        size_t c = (i * 3 + (glorp_splitmix64(rng) & 7)) % clusters;
        double spread = (c == 0) ? 0.25 : 0.65;
        for (size_t j = 0; j < d; ++j) {
            X(i, j) = centers(c, j) + spread * rand_signed(rng);
        }
    }
    return X;
}

DenseMatrix build_kernel_matrix(const DenseMatrix& X, KernelKind kind, double lengthscale) {
    const size_t n = X.rows;
    const size_t d = X.cols;
    DenseMatrix K(n, n);
    const double inv_2l2 = 1.0 / (2.0 * lengthscale * lengthscale);
    const double sqrt3_l = sqrt(3.0) / lengthscale;

    for (size_t i = 0; i < n; ++i) {
        K(i, i) = 1.0;
        for (size_t j = i + 1; j < n; ++j) {
            double dist2 = 0.0;
            for (size_t k = 0; k < d; ++k) {
                double diff = X(i, k) - X(j, k);
                dist2 += diff * diff;
            }
            double val = 0.0;
            if (kind == KernelKind::RbfGaussian) {
                val = exp(-dist2 * inv_2l2);
            } else {
                double r = sqrt3_l * sqrt(dist2);
                val = (1.0 + r) * exp(-r);
            }
            K(i, j) = val;
            K(j, i) = val;
        }
    }
    return K;
}

DoubleVec build_target_signal(const DenseMatrix& X, uint64_t* rng) {
    const size_t n = X.rows;
    const size_t d = X.cols;
    DoubleVec y(n);
    for (size_t i = 0; i < n; ++i) {
        double s = 0.0;
        for (size_t j = 0; j < d; ++j) {
            s += sin(X(i, j)) * (1.0 / (1.0 + 0.5 * static_cast<double>(j)));
        }
        y[i] = s + 0.05 * rand_signed(rng);
    }
    return y;
}

} // namespace nystrom
