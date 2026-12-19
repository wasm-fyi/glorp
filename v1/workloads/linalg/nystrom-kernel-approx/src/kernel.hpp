#ifndef NYSTROM_KERNEL_HPP
#define NYSTROM_KERNEL_HPP

#include "matrix.hpp"

namespace nystrom {

enum class KernelKind {
    RbfGaussian,
    Matern32,
};

/* Generates n points in d dimensions organized into skewed anisotropic clusters. */
DenseMatrix generate_point_cloud(size_t n, size_t d, size_t clusters, uint64_t* rng);

/* Evaluates full n x n kernel Gram matrix and smooth regression targets y. */
DenseMatrix build_kernel_matrix(const DenseMatrix& X, KernelKind kind, double lengthscale);
DoubleVec build_target_signal(const DenseMatrix& X, uint64_t* rng);

} // namespace nystrom

#endif
